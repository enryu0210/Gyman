-- 앱 계정은 업무 행만 다룬다. 새 프로젝트의 기본 부여값에 관계없이 같은 경계를 적용한다.
BEGIN;
SET LOCAL lock_timeout = '5s';

REVOKE CREATE ON SCHEMA public FROM PUBLIC, anon, authenticated;
REVOKE ALL ON ALL TABLES IN SCHEMA private FROM PUBLIC, anon, authenticated;
REVOKE ALL ON ALL SEQUENCES IN SCHEMA private FROM PUBLIC, anon, authenticated;
REVOKE ALL ON ALL TABLES IN SCHEMA public FROM PUBLIC, anon;
REVOKE ALL ON ALL SEQUENCES IN SCHEMA public FROM PUBLIC, anon;
REVOKE TRUNCATE, REFERENCES, TRIGGER ON ALL TABLES IN SCHEMA public FROM authenticated;
REVOKE INSERT, UPDATE, DELETE ON public.admin_profiles FROM authenticated;
REVOKE INSERT, DELETE ON public.trainer_profiles FROM authenticated;

-- 공개 함수의 기본 실행 권한을 없앤다. 확장 모듈과 플랫폼 소유 함수는 건드리지 않는다.
-- 기존에 로그인 역할의 명시적 권한을 받은 함수는 그 권한을 유지한다.
DO $$
DECLARE
  target record;
BEGIN
  FOR target IN
    SELECT p.oid::regprocedure AS signature, p.prorettype = 'trigger'::regtype AS internal_only
    FROM pg_proc p
    WHERE p.pronamespace='public'::regnamespace AND p.prokind='f'
      AND p.proowner=(SELECT oid FROM pg_roles WHERE rolname=current_user)
      AND NOT EXISTS (SELECT FROM pg_depend d WHERE d.classid='pg_proc'::regclass
        AND d.objid=p.oid AND d.deptype='e')
  LOOP
    EXECUTE format('REVOKE EXECUTE ON FUNCTION %s FROM PUBLIC, anon',target.signature);
    IF target.internal_only THEN
      EXECUTE format('REVOKE EXECUTE ON FUNCTION %s FROM authenticated',target.signature);
    END IF;
  END LOOP;
END;
$$;

-- 로그인 전에 업무 표를 열지 않고 수신자 일치 여부만 검사한다.
GRANT EXECUTE ON FUNCTION public.preview_center_admin_invite(text,text),
  public.preview_center_trainer_invite(text,text) TO anon, authenticated;
GRANT EXECUTE ON FUNCTION public.current_admin_center_id(), public.current_member_profile_id(),
  public.current_user_role(), public.is_member_of_trainer(uuid), public.are_chat_peers(uuid,uuid)
  TO authenticated;
REVOKE EXECUTE ON FUNCTION public.enqueue_pre_session_notices(),
  public.prepare_member_deletion(uuid,text,text), public.pending_departure_images(uuid)
  FROM PUBLIC, anon, authenticated;

-- 휴면 센터 및 역할이 겹친 잘못된 계정에는 관리 범위를 내주지 않는다.
CREATE OR REPLACE FUNCTION public.current_admin_center_id() RETURNS uuid
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$
  SELECT a.center_id
  FROM public.admin_profiles a
  JOIN public.centers c ON c.id=a.center_id AND c.deleted_at IS NULL
  WHERE a.user_id=auth.uid() AND a.deleted_at IS NULL AND NOT a.is_service_operator
    AND NOT EXISTS (SELECT FROM public.member_profiles m WHERE m.user_id=a.user_id AND m.deleted_at IS NULL)
    AND NOT EXISTS (SELECT FROM public.trainer_profiles t WHERE t.user_id=a.user_id
      AND (t.center_id IS DISTINCT FROM a.center_id OR t.deleted_at IS NOT NULL))
$$;

-- 이메일·정지·삭제 상태는 사용자 입력이나 화면의 역할 표시 대신 인증 서버에서 판정한다.
CREATE OR REPLACE FUNCTION private.confirmed_account(p_user uuid) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $$
  SELECT EXISTS (SELECT FROM auth.users u WHERE u.id=p_user AND u.deleted_at IS NULL
    AND NOT u.is_anonymous AND u.email_confirmed_at IS NOT NULL AND btrim(u.email)<>''
    AND coalesce(u.email_change,'')='' AND (u.banned_until IS NULL OR u.banned_until<=now()))
$$;
REVOKE ALL ON FUNCTION private.confirmed_account(uuid) FROM PUBLIC, anon, authenticated;

-- 로그아웃된 세션과 남은 기기의 세션을 구분한다. 식별자가 없거나 형식이 다르면 거절한다.
CREATE OR REPLACE FUNCTION private.session_active() RETURNS boolean
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $$
DECLARE
  session_key uuid;
BEGIN
  session_key := (auth.jwt()->>'session_id')::uuid;
  RETURN EXISTS (
    SELECT FROM auth.sessions s JOIN auth.users u ON u.id=s.user_id
    WHERE s.id=session_key AND s.user_id=auth.uid()
      AND (s.not_after IS NULL OR s.not_after>now())
      AND u.deleted_at IS NULL AND NOT u.is_anonymous
      AND (u.banned_until IS NULL OR u.banned_until<=now())
  );
EXCEPTION WHEN invalid_text_representation THEN RETURN false;
END;
$$;
REVOKE ALL ON FUNCTION private.session_active() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION private.session_active() TO authenticated;

-- 가입이 완료되는 바로 그 시점에 같은 계정의 다른 역할 연결과 발급자의 권한 회수를 확인한다.
CREATE OR REPLACE FUNCTION public.accept_center_admin_invite(p_code text)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE
  actor uuid := auth.uid();
  item private.center_admin_invites%ROWTYPE;
  addr text;
BEGIN
  IF actor IS NULL THEN RETURN NULL; END IF;
  SELECT * INTO item FROM private.center_admin_invites
    WHERE code_hash=sha256(convert_to(upper(btrim(p_code)),'UTF8'))
      AND accepted_at IS NULL AND revoked_at IS NULL FOR UPDATE;
  IF NOT FOUND OR (item.recipient_id IS NOT NULL AND item.recipient_id<>actor) THEN
    RETURN NULL;
  END IF;
  SELECT lower(email) INTO addr FROM auth.users WHERE id=actor FOR UPDATE;
  IF NOT private.confirmed_account(actor) OR addr IS DISTINCT FROM item.recipient_email
    OR NOT private.can_manage_invited_center(actor,item.center_id) THEN RETURN NULL; END IF;

  PERFORM 1 FROM public.centers WHERE id=item.center_id AND deleted_at IS NULL FOR SHARE;
  IF NOT FOUND THEN RETURN NULL; END IF;
  PERFORM 1 FROM public.admin_profiles WHERE user_id=item.issued_by AND is_service_operator
    AND center_id IS NULL AND deleted_at IS NULL FOR SHARE;
  IF NOT FOUND OR NOT private.confirmed_account(item.issued_by) OR item.expires_at<=clock_timestamp()
    OR public.preview_center_admin_invite(p_code,addr) IS NULL THEN RETURN NULL; END IF;
  INSERT INTO public.admin_profiles(user_id,center_id,name,is_service_operator)
    VALUES(actor,item.center_id,item.recipient_name,false) ON CONFLICT(user_id) DO NOTHING;
  IF NOT FOUND THEN RETURN NULL; END IF;
  UPDATE private.center_admin_invites SET accepted_by=actor,accepted_at=now() WHERE id=item.id;
  RETURN item.center_id;
END;
$$;
REVOKE ALL ON FUNCTION public.accept_center_admin_invite(text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.accept_center_admin_invite(text) TO authenticated;
-- 세션 검사는 인증 RPC와 일반 데이터 요청 양쪽에서 적용한다.
-- 전용 센터는 같은 검사를 포함한 센터용 진입점으로 이어서 교체한다.
DO $$
BEGIN
  IF EXISTS(SELECT FROM pg_db_role_setting s,unnest(s.setconfig) AS setting
    WHERE setrole IN (0,'authenticator'::regrole) AND setting LIKE 'pgrst.db_pre_request=_%'
      AND setting NOT IN ('pgrst.db_pre_request=gyman_guard.check_session','pgrst.db_pre_request=center_ops.check_request'))
    THEN RAISE EXCEPTION '기존 요청 전 검사와의 통합이 필요합니다.'; END IF;
END;
$$;
CREATE SCHEMA IF NOT EXISTS gyman_guard;
REVOKE ALL ON SCHEMA gyman_guard FROM PUBLIC, anon, authenticated, service_role;
GRANT USAGE ON SCHEMA gyman_guard TO anon, authenticated, service_role;
CREATE OR REPLACE FUNCTION gyman_guard.check_session() RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
BEGIN
  IF current_setting('role',true)='authenticated' AND NOT private.session_active() THEN
    RAISE SQLSTATE 'PT401' USING MESSAGE='로그인이 만료되었습니다. 다시 로그인해 주세요.';
  END IF;
END;
$$;
REVOKE ALL ON FUNCTION gyman_guard.check_session() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION gyman_guard.check_session() TO anon,authenticated,service_role;
DO $$
BEGIN
  IF NOT EXISTS(SELECT FROM pg_db_role_setting s,unnest(s.setconfig) AS setting
    WHERE setrole='authenticator'::regrole AND setting='pgrst.db_pre_request=center_ops.check_request') THEN
    ALTER ROLE authenticator SET pgrst.db_pre_request='gyman_guard.check_session';
  END IF;
END;
$$;
NOTIFY pgrst,'reload config';
NOTIFY pgrst,'reload schema';
COMMIT;
