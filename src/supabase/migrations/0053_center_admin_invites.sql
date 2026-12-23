-- 센터 관리자 초대는 회원 연결과 분리한다. 발급 시점에는 계정이나 권한을 만들지 않는다.
BEGIN;
SET LOCAL lock_timeout = '5s';

CREATE TABLE IF NOT EXISTS private.center_admin_invites (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  center_id uuid NOT NULL REFERENCES public.centers(id),
  recipient_email text NOT NULL,
  recipient_name text NOT NULL,
  recipient_id uuid,
  code_hash bytea UNIQUE NOT NULL,
  issued_by uuid NOT NULL DEFAULT auth.uid(),
  issued_at timestamptz NOT NULL DEFAULT now(),
  expires_at timestamptz NOT NULL DEFAULT now() + interval '72 hours',
  revoked_at timestamptz,
  accepted_at timestamptz,
  accepted_by uuid,
  CHECK ((accepted_at IS NULL) = (accepted_by IS NULL)),
  CHECK (accepted_at IS NULL OR revoked_at IS NULL)
);
ALTER TABLE private.center_admin_invites ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON private.center_admin_invites FROM PUBLIC, anon, authenticated;
CREATE INDEX IF NOT EXISTS admin_invites_center ON private.center_admin_invites(center_id, issued_at DESC);
-- 관리 센터는 계정당 하나다. 여러 운영자가 발급하더라도 동시에 유효한 초대는 한 개만 남긴다.
CREATE UNIQUE INDEX IF NOT EXISTS admin_invites_open ON private.center_admin_invites(recipient_email)
  WHERE accepted_at IS NULL AND revoked_at IS NULL;

-- 운영 중인 서비스 계정과 다른 센터 관리자를 덮어쓰지 않는다. 같은 센터 트레이너만 겸직할 수 있다.
CREATE OR REPLACE FUNCTION private.can_manage_invited_center(p_user uuid, p_center uuid)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$
  SELECT NOT EXISTS (SELECT 1 FROM public.admin_profiles WHERE user_id=p_user)
     AND NOT EXISTS (SELECT 1 FROM public.member_profiles WHERE user_id=p_user AND deleted_at IS NULL)
     AND NOT EXISTS (SELECT 1 FROM public.trainer_profiles WHERE user_id=p_user
                     AND (deleted_at IS NOT NULL OR center_id IS DISTINCT FROM p_center))
$$;
REVOKE ALL ON FUNCTION private.can_manage_invited_center(uuid,uuid) FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.operator_issue_admin_invite(
  p_center_id uuid, p_name text, p_email text, p_replace_id uuid DEFAULT NULL
) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE
  addr text := lower(btrim(p_email));
  label text := btrim(p_name);
  target uuid;
  invitation private.center_admin_invites%ROWTYPE;
  plain text := 'ADM-' || upper(replace(gen_random_uuid()::text, '-', ''));
BEGIN
  PERFORM private.require_service_operator();
  IF label IS NULL OR length(label) NOT BETWEEN 1 AND 50 OR label ~ '[[:cntrl:]]'
     OR addr IS NULL OR length(addr) > 254
     OR addr !~ '^[a-z0-9_+-]+([.][a-z0-9_+-]+)*@[a-z0-9-]+([.][a-z0-9-]+)+$' THEN
    RAISE EXCEPTION '이름과 이메일을 확인해 주세요.' USING ERRCODE='22023';
  END IF;
  PERFORM 1 FROM public.centers WHERE id=p_center_id AND deleted_at IS NULL FOR SHARE;
  IF NOT FOUND THEN RAISE EXCEPTION '센터를 확인해 주세요.' USING ERRCODE='22023'; END IF;

  PERFORM pg_advisory_xact_lock(hashtext('admin-invite:' || addr));
  SELECT id INTO target FROM auth.users WHERE lower(email)=addr AND deleted_at IS NULL;
  IF NOT private.can_manage_invited_center(target,p_center_id) THEN
    RAISE EXCEPTION '이 계정에는 센터 관리자 권한을 추가할 수 없습니다.' USING ERRCODE='P1001';
  END IF;
  IF p_replace_id IS NOT NULL THEN
    -- 재발급은 기존 초대와 수신자·센터가 모두 같은 경우에만 원자적으로 교체한다.
    UPDATE private.center_admin_invites SET revoked_at=now()
      WHERE id=p_replace_id AND center_id=p_center_id AND recipient_email=addr
        AND accepted_at IS NULL AND revoked_at IS NULL;
    IF NOT FOUND THEN RAISE EXCEPTION '초대 상태가 변경됐습니다.' USING ERRCODE='40001'; END IF;
  END IF;
  UPDATE private.center_admin_invites SET revoked_at=now()
    WHERE recipient_email=addr AND expires_at<=now() AND revoked_at IS NULL AND accepted_at IS NULL;
  INSERT INTO private.center_admin_invites(center_id,recipient_name,recipient_email,recipient_id,code_hash)
    VALUES (p_center_id,label,addr,target,sha256(convert_to(plain,'UTF8'))) RETURNING * INTO invitation;
  -- 원문은 발급 응답 한 번에만 포함하며 목록·로그·DB에는 남기지 않는다.
  RETURN jsonb_build_object('id',invitation.id,'code',plain,'expires_at',invitation.expires_at);
END
$$;

CREATE OR REPLACE FUNCTION public.operator_admin_invites(p_center_id uuid)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' AS $$
BEGIN
  PERFORM private.require_service_operator();
  IF NOT EXISTS (SELECT 1 FROM public.centers WHERE id=p_center_id AND deleted_at IS NULL) THEN
    RAISE EXCEPTION '유효한 센터가 아닙니다.' USING ERRCODE='22023';
  END IF;
  RETURN jsonb_build_object(
    'manager_count', (SELECT count(*) FROM public.admin_profiles WHERE center_id=p_center_id
                      AND deleted_at IS NULL AND NOT is_service_operator),
    'invites', (SELECT coalesce(jsonb_agg(i ORDER BY i.issued_at DESC),'[]'::jsonb)
      FROM (
        SELECT id, recipient_name, recipient_email, issued_at, expires_at,
          CASE WHEN accepted_at IS NOT NULL THEN 'accepted'
               WHEN revoked_at IS NOT NULL THEN 'revoked'
               WHEN expires_at<=now() THEN 'expired' ELSE 'pending' END AS status
        FROM private.center_admin_invites WHERE center_id=p_center_id
      ) i)
  );
END
$$;

CREATE OR REPLACE FUNCTION public.operator_cancel_admin_invite(p_id uuid)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
BEGIN
  PERFORM private.require_service_operator();
  UPDATE private.center_admin_invites SET revoked_at=now()
    WHERE id=p_id AND accepted_at IS NULL AND revoked_at IS NULL;
  IF NOT FOUND THEN RAISE EXCEPTION '이미 처리된 초대입니다.' USING ERRCODE='40001'; END IF;
END
$$;

-- 가입 전에는 코드와 수신 이메일이 모두 정확할 때만 센터명을 알려 준다.
-- 발급자의 운영 권한이 회수되면 기존 미사용 초대도 수락할 수 없다.
CREATE OR REPLACE FUNCTION public.preview_center_admin_invite(p_code text,p_email text)
RETURNS text LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$
  SELECT c.name FROM private.center_admin_invites i
  JOIN public.centers c ON c.id=i.center_id AND c.deleted_at IS NULL
  JOIN public.admin_profiles a ON a.user_id=i.issued_by AND a.is_service_operator
    AND a.deleted_at IS NULL AND a.center_id IS NULL
  WHERE i.code_hash=sha256(convert_to(upper(btrim(p_code)),'UTF8'))
    AND i.recipient_email=lower(btrim(p_email)) AND i.expires_at>now()
    AND i.revoked_at IS NULL AND i.accepted_at IS NULL
    AND NOT EXISTS (SELECT 1 FROM public.trainer_profiles WHERE user_id=a.user_id AND deleted_at IS NULL)
    AND NOT EXISTS (SELECT 1 FROM public.member_profiles WHERE user_id=a.user_id AND deleted_at IS NULL)
$$;

-- 대상 계정과 권한은 인증 세션과 초대장으로만 결정한다. 클라이언트에서 센터나 역할을 받지 않는다.
CREATE OR REPLACE FUNCTION public.accept_center_admin_invite(p_code text)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE
  actor uuid := auth.uid();
  addr text;
  item private.center_admin_invites%ROWTYPE;
BEGIN
  SELECT * INTO item FROM private.center_admin_invites
    WHERE code_hash=sha256(convert_to(upper(btrim(p_code)),'UTF8'))
      AND accepted_at IS NULL AND revoked_at IS NULL FOR UPDATE;
  IF NOT FOUND OR actor IS NULL OR (item.recipient_id IS NOT NULL AND item.recipient_id<>actor) THEN
    RETURN NULL;
  END IF;
  SELECT lower(email) INTO addr FROM auth.users
    WHERE id=actor AND email_confirmed_at IS NOT NULL AND deleted_at IS NULL
      AND (banned_until IS NULL OR banned_until<=now()) AND NOT is_anonymous
      AND coalesce(email_change,'')='' FOR UPDATE;
  IF addr IS NULL OR addr<>item.recipient_email OR item.expires_at<=clock_timestamp()
     OR public.preview_center_admin_invite(p_code,addr) IS NULL
     OR NOT private.can_manage_invited_center(actor,item.center_id) THEN
    RETURN NULL;
  END IF;
  PERFORM 1 FROM public.centers WHERE id=item.center_id AND deleted_at IS NULL FOR SHARE;
  IF NOT FOUND THEN RETURN NULL; END IF;
  INSERT INTO public.admin_profiles(user_id,center_id,name,is_service_operator)
    VALUES(actor,item.center_id,item.recipient_name,false) ON CONFLICT (user_id) DO NOTHING;
  IF NOT FOUND THEN RETURN NULL; END IF;
  UPDATE private.center_admin_invites SET accepted_by=actor,accepted_at=now() WHERE id=item.id;
  RETURN item.center_id;
END
$$;

REVOKE ALL ON FUNCTION public.operator_issue_admin_invite(uuid,text,text,uuid),
  public.operator_admin_invites(uuid), public.operator_cancel_admin_invite(uuid),
  public.accept_center_admin_invite(text), public.preview_center_admin_invite(text,text)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.operator_issue_admin_invite(uuid,text,text,uuid),
  public.operator_admin_invites(uuid), public.operator_cancel_admin_invite(uuid),
  public.accept_center_admin_invite(text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.preview_center_admin_invite(text,text) TO anon,authenticated;
NOTIFY pgrst, 'reload schema';
COMMIT;
