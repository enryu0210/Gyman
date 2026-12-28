-- 별도 운영 프로젝트에서 0082 이후 한 번만 적용한다. 기존 베타의 자동 마이그레이션에 넣지 않는다.
BEGIN;
SET LOCAL lock_timeout='5s';

-- 다른 접근 검사를 교체하면 기존 보호가 사라지므로 먼저 중단한다.
DO $$
BEGIN
  IF EXISTS (
    SELECT FROM pg_db_role_setting s, unnest(s.setconfig) AS setting
    WHERE setrole IN (0, 'authenticator'::regrole)
      AND setting LIKE 'pgrst.db_pre_request=_%'
      AND setting NOT IN ('pgrst.db_pre_request=center_ops.check_request','pgrst.db_pre_request=gyman_guard.check_session')
  ) THEN RAISE EXCEPTION '기존 요청 전 검사가 있습니다. 먼저 통합 여부를 확인하세요.'; END IF;
END;
$$;

CREATE SCHEMA IF NOT EXISTS center_ops;
REVOKE ALL ON SCHEMA center_ops FROM PUBLIC,anon,authenticated;
GRANT USAGE ON SCHEMA center_ops TO authenticated;

-- 이름, 연락처, 입력 본문, 초대 코드, 토큰은 보관하지 않는다.
-- 탈퇴나 인수인계가 과거 접근 이력을 바꾸지 않도록 업무 식별자를 외래 키로 연결하지 않는다.
CREATE TABLE IF NOT EXISTS center_ops.staff_access (
  event_id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  recorded_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  actor_id uuid NOT NULL,
  center_id uuid,
  source_ip inet,
  action text NOT NULL,
  resource text NOT NULL,
  member_id uuid,
  record_id uuid,
  report_start date
);
-- 앞선 시험본의 이력을 남긴 채 파일 링크 항목을 추가할 수 있게 제약도 함께 갱신한다.
ALTER TABLE center_ops.staff_access DROP CONSTRAINT IF EXISTS staff_access_action_check;
ALTER TABLE center_ops.staff_access ADD CONSTRAINT staff_access_action_check
  CHECK (action IN ('목록','상세','내보내기 요청','파일 링크','INSERT','UPDATE','DELETE'));
CREATE INDEX IF NOT EXISTS staff_access_time ON center_ops.staff_access(recorded_at);
ALTER TABLE center_ops.staff_access ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON center_ops.staff_access FROM PUBLIC,anon,authenticated,service_role;

-- 베타에 남아 있는 동의가 운영 동의로 인정되지 않도록 읽기와 갱신에 같은 버전을 쓴다.
CREATE OR REPLACE FUNCTION public.accept_required_documents(
  p_user uuid, p_terms text, p_privacy text, p_terms_accepted boolean, p_privacy_accepted boolean
) RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
BEGIN
  IF auth.uid() IS NULL OR auth.uid() IS DISTINCT FROM p_user THEN
    RAISE SQLSTATE '42501' USING MESSAGE='계정을 다시 확인해 주세요.';
  END IF;
  IF p_terms IS DISTINCT FROM '2026-12-17' OR p_privacy IS DISTINCT FROM '2026-12-24.center.3'
    OR p_terms_accepted IS NOT TRUE OR p_privacy_accepted IS NOT TRUE THEN
    RAISE SQLSTATE 'PT409' USING MESSAGE='최신 문서 두 건을 모두 확인해 주세요.';
  END IF;
  INSERT INTO public.user_consents AS current_doc(user_id,terms_version,privacy_version)
    VALUES(p_user,p_terms,p_privacy)
    ON CONFLICT(user_id) DO UPDATE SET terms_version=p_terms,privacy_version=p_privacy,agreed_at=clock_timestamp()
      WHERE (current_doc.terms_version,current_doc.privacy_version) IS DISTINCT FROM (p_terms,p_privacy);
END;
$$;
REVOKE ALL ON FUNCTION public.accept_required_documents(uuid,text,text,boolean,boolean) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.accept_required_documents(uuid,text,text,boolean,boolean) TO authenticated;

CREATE OR REPLACE FUNCTION center_ops.documents_ready() RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $$
  -- 파일 저장소와 실시간 수신에는 HTTP 요청 전 검사가 적용되지 않아 여기서도 세션을 검사한다.
  SELECT private.business_session() AND EXISTS (SELECT FROM public.user_consents WHERE user_id=auth.uid()
    AND terms_version='2026-12-17' AND privacy_version='2026-12-24.center.3');
$$;

-- 최초 가입의 직접 INSERT도 필수 문서 버전을 검사한다. 기존 동의와 선택 항목은 그대로 둔다.
DROP POLICY IF EXISTS center_live_session ON public.user_consents;
CREATE POLICY center_live_session ON public.user_consents AS RESTRICTIVE TO authenticated
  USING ((SELECT private.session_active())) WITH CHECK ((SELECT private.session_active()));
DROP POLICY IF EXISTS center_registration ON public.user_consents;
CREATE POLICY center_registration ON public.user_consents AS RESTRICTIVE FOR INSERT TO authenticated
  WITH CHECK (terms_version='2026-12-17' AND privacy_version='2026-12-24.center.3');

-- 신뢰할 수 있는 프록시가 주소를 대체하는지 운영 전에 별도로 확인한다.
-- 잘못된 주소를 원문 그대로 저장하거나 인증·권한 판단에 이용하지 않는다.
CREATE OR REPLACE FUNCTION center_ops.request_ip() RETURNS inet
LANGUAGE plpgsql STABLE SET search_path='' AS $$
DECLARE
  headers jsonb := nullif(current_setting('request.headers',true),'')::jsonb;
  address text := trim(split_part(headers->>'x-forwarded-for',',',1));
BEGIN
  IF address ~ '^[0-9a-fA-F.:]{2,45}$' THEN RETURN address::inet; END IF;
  RETURN NULL;
EXCEPTION WHEN invalid_text_representation THEN RETURN NULL;
END;
$$;

-- HTTP 조회는 읽기 전용 트랜잭션이다. 요청 단계는 서버 로그로 남기고 성공 기록과 분리한다.
CREATE OR REPLACE FUNCTION center_ops.check_request() RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE
  path text := current_setting('request.path',true);
  method text := current_setting('request.method',true);
  headers jsonb := nullif(current_setting('request.headers',true),'')::jsonb;
  actor uuid := auth.uid();
  reason text;
BEGIN
  IF current_setting('role',true) <> 'authenticated' THEN RETURN; END IF;
  IF actor IS NULL THEN RAISE SQLSTATE '42501' USING MESSAGE='로그인이 필요합니다.'; END IF;
  -- 서버가 보관하는 동의 버전과 행 권한이 기준이다. 호환성 표시는 권한을 부여하지 않는다.
  IF NOT private.session_active() THEN
    reason := 'session';
  ELSIF headers->>'x-gyman-client' IS DISTINCT FROM 'center-1' THEN
    reason := 'update';
  ELSIF path='/rpc/account_security_status' THEN
    RETURN;
  ELSIF path NOT IN ('/user_consents','/rpc/accept_required_documents') AND private.admin_needs_mfa() THEN
    reason := 'mfa';
  ELSIF NOT (
      (path='/user_consents' AND method IN ('GET','HEAD','POST'))
      OR (path='/rpc/accept_required_documents' AND method='POST')
    ) AND NOT center_ops.documents_ready() THEN
    reason := 'documents';
  END IF;
  IF reason IS NOT NULL OR EXISTS(SELECT FROM public.trainer_profiles WHERE user_id=actor AND deleted_at IS NULL)
    OR EXISTS(SELECT FROM public.admin_profiles WHERE user_id=actor AND deleted_at IS NULL) THEN
    -- 허용된 형태의 경로만 기록해 필터 값, 입력 원문이나 헤더를 로그에 넣지 않는다.
    RAISE LOG 'gyman_access %', jsonb_build_object('actor',actor,'at',clock_timestamp(),
      'ip',center_ops.request_ip(),'method',method,'resource',
      CASE WHEN path ~ '^/(rpc/)?[a-z_][a-z_0-9]{0,62}$' THEN path ELSE 'other' END,
      'decision',coalesce(reason,'continue'));
  END IF;
  IF reason='session' THEN RAISE SQLSTATE 'PT401' USING MESSAGE='로그인이 만료되었습니다. 다시 로그인해 주세요.'; END IF;
  IF reason='update' THEN RAISE SQLSTATE 'PT426' USING MESSAGE='최신 센터 앱으로 다시 접속해 주세요.'; END IF;
  IF reason='mfa' THEN RAISE SQLSTATE 'PT403' USING MESSAGE='2단계 인증이 필요합니다.'; END IF;
  IF reason='documents' THEN RAISE SQLSTATE 'PT403' USING MESSAGE='이용약관과 개인정보 처리방침을 확인해 주세요.'; END IF;
END;
$$;

-- 0079 이후 생성된 영상 공개 표에도 공통 세션 검사를 독립적으로 적용한다.
-- 향후 조회 정책이 추가되더라도 이 조건과 복원 검사 기준을 유지한다.
DROP POLICY IF EXISTS gyman_verified_session ON public.class_video_publications;
CREATE POLICY gyman_verified_session ON public.class_video_publications AS RESTRICTIVE TO authenticated
  USING ((SELECT private.business_session())) WITH CHECK ((SELECT private.business_session()));

-- 저장소와 실시간 구독은 REST 요청 전 검사만으로 보호되지 않는다.
-- 기존 담당자·소속 정책에 필수 문서 조건을 추가하며 기존 허용 범위를 넓히지 않는다.
DO $$
DECLARE
  target regclass;
BEGIN
  FOR target IN SELECT c.oid::regclass FROM pg_class c WHERE c.relkind='r'
    AND c.relrowsecurity AND ((c.relnamespace='public'::regnamespace AND c.relname<>'user_consents')
      OR c.oid='storage.objects'::regclass)
  LOOP
    EXECUTE format('DROP POLICY IF EXISTS center_documents ON %s',target);
    EXECUTE format('CREATE POLICY center_documents ON %s AS RESTRICTIVE FOR ALL TO authenticated
      USING ((SELECT center_ops.documents_ready())) WITH CHECK ((SELECT center_ops.documents_ready()))',target);
  END LOOP;
END;
$$;

-- 호출자 권한으로 조회한 행만 남긴다. 이 보조 함수가 있는 스키마를 외부에 공개하지 않는다.
CREATE OR REPLACE FUNCTION center_ops.record_card(p_member uuid,p_list boolean) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
BEGIN
  INSERT INTO center_ops.staff_access(actor_id,center_id,source_ip,action,resource,member_id,record_id)
    SELECT auth.uid(),t.center_id,center_ops.request_ip(),CASE WHEN p_list THEN '목록' ELSE '상세' END,
      'member_profiles',p_member,p_member
      FROM public.trainer_profiles t WHERE t.user_id=auth.uid() AND t.deleted_at IS NULL;
  IF NOT FOUND THEN RAISE SQLSTATE '42501' USING MESSAGE='담당자를 확인해 주세요.'; END IF;
END;
$$;

CREATE OR REPLACE FUNCTION public.center_member_cards(p_member uuid DEFAULT NULL)
RETURNS SETOF public.v_trainer_members
LANGUAGE plpgsql VOLATILE SECURITY INVOKER SET search_path='' AS $$
DECLARE
  card public.v_trainer_members%ROWTYPE;
BEGIN
  IF NOT center_ops.documents_ready() THEN RAISE SQLSTATE '42501' USING MESSAGE='필수 문서 확인이 필요합니다.'; END IF;
  FOR card IN SELECT m.* FROM public.v_trainer_members m
      WHERE p_member IS NULL OR m.id=p_member ORDER BY m.name,m.id
  LOOP
    PERFORM center_ops.record_card(card.id,p_member IS NULL);
    RETURN NEXT card;
  END LOOP;
END;
$$;

-- 실제 확정된 변경만 기록한다. 본문 보관이나 실패한 변경의 성공 집계를 피한다.
CREATE OR REPLACE FUNCTION center_ops.record_change() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE
  actor uuid := auth.uid();
  center uuid;
  subject uuid;
  record_key uuid;
  lesson uuid;
  contract uuid;
BEGIN
  IF actor IS NULL THEN RETURN NULL; END IF;
  SELECT center_id INTO center FROM (
    SELECT center_id FROM public.trainer_profiles WHERE user_id=actor AND deleted_at IS NULL
    UNION ALL SELECT center_id FROM public.admin_profiles WHERE user_id=actor AND deleted_at IS NULL
  ) AS roles LIMIT 1;
  IF NOT FOUND THEN RETURN NULL; END IF;
  IF TG_TABLE_NAME='messages' THEN
    record_key := CASE WHEN TG_OP='DELETE' THEN OLD.id ELSE NEW.id END;
    SELECT id INTO subject FROM public.member_profiles
      WHERE user_id = CASE WHEN TG_OP='DELETE'
        THEN CASE WHEN OLD.sender_id=actor THEN OLD.receiver_id ELSE OLD.sender_id END
        ELSE CASE WHEN NEW.sender_id=actor THEN NEW.receiver_id ELSE NEW.sender_id END END;
  ELSIF TG_TABLE_NAME='session_records' THEN
    lesson := CASE WHEN TG_OP='DELETE' THEN OLD.session_id ELSE NEW.session_id END;
    record_key := lesson;
    SELECT contract_id INTO contract FROM public.sessions WHERE id=lesson;
  ELSE
    record_key := CASE WHEN TG_OP='DELETE' THEN OLD.id ELSE NEW.id END;
    IF TG_TABLE_NAME='member_profiles' THEN subject := record_key;
    ELSIF TG_TABLE_NAME='sessions' THEN
      contract := CASE WHEN TG_OP='DELETE' THEN OLD.contract_id ELSE NEW.contract_id END;
    ELSIF TG_TABLE_NAME='outgoing_notifications' THEN
      subject := CASE WHEN TG_OP='DELETE' THEN OLD.target_member_id ELSE NEW.target_member_id END;
    ELSE
      subject := CASE WHEN TG_OP='DELETE' THEN OLD.member_id ELSE NEW.member_id END;
    END IF;
  END IF;
  IF contract IS NOT NULL THEN SELECT member_id INTO subject FROM public.pt_contracts WHERE id=contract; END IF;
  INSERT INTO center_ops.staff_access(actor_id,center_id,source_ip,action,resource,member_id,record_id)
    VALUES(actor,center,center_ops.request_ip(),TG_OP,TG_TABLE_NAME,subject,record_key);
  RETURN NULL;
END;
$$;
DO $$
DECLARE
  item text;
BEGIN
  FOREACH item IN ARRAY ARRAY['member_profiles','pt_contracts','sessions','session_records',
    'member_notes','member_conditions','body_measurements','body_assessments','class_videos','outgoing_notifications','messages']
  LOOP
    EXECUTE format('DROP TRIGGER IF EXISTS staff_change ON public.%I',item);
    EXECUTE format('CREATE TRIGGER staff_change AFTER INSERT OR UPDATE OR DELETE ON public.%I
      FOR EACH ROW EXECUTE FUNCTION center_ops.record_change()',item);
  END LOOP;
END;
$$;

-- 파일이 실제로 재생되었는지는 추정하지 않는다. 링크를 받은 앱이 본인에게 보이는
-- 대화나 영상 번호를 찾은 경우만 기록한다. 서명 주소나 파일 이름은 저장하지 않는다.
CREATE OR REPLACE FUNCTION center_ops.record_media(p_kind text,p_id uuid,p_member uuid,p_peer uuid)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE
  staff_center uuid;
  subject uuid := p_member;
BEGIN
  SELECT center_id INTO staff_center FROM public.trainer_profiles
    WHERE user_id=auth.uid() AND deleted_at IS NULL;
  IF NOT FOUND THEN RETURN; END IF;
  IF p_kind='chat-images' THEN
    SELECT id INTO subject FROM public.member_profiles WHERE user_id=p_peer;
  END IF;
  INSERT INTO center_ops.staff_access(actor_id,center_id,source_ip,action,resource,member_id,record_id)
    VALUES(auth.uid(),staff_center,center_ops.request_ip(),'파일 링크',p_kind,subject,p_id);
END;
$$;

-- 이전 서명이 남으면 기본 인자를 생략하는 기존 앱의 호출이 모호해진다.
DROP FUNCTION IF EXISTS public.record_center_media(text,text);
CREATE OR REPLACE FUNCTION public.record_center_media(p_bucket text,p_path text,p_message_id uuid DEFAULT NULL)
-- 채팅·영상의 기존 행 권한 함수가 public 안의 표를 스키마 없이 참조한다.
RETURNS void LANGUAGE plpgsql SECURITY INVOKER SET search_path=pg_catalog,public,pg_temp AS $$
DECLARE
  item uuid;
  subject uuid;
  peer uuid;
BEGIN
  IF NOT center_ops.documents_ready() THEN RAISE insufficient_privilege; END IF;
  IF p_bucket='chat-images' THEN
    -- 구버전도 대상이 하나일 때만 허용한다. 최신 대화로 추측하면 다른 회원에게 귀속될 수 있다.
    BEGIN
      SELECT id,CASE WHEN sender_id=auth.uid() THEN receiver_id ELSE sender_id END INTO STRICT item,peer
        FROM public.messages WHERE image_path=p_path AND auth.uid() IN (sender_id,receiver_id)
          AND (p_message_id IS NULL OR id=p_message_id);
    EXCEPTION WHEN no_data_found OR too_many_rows THEN
      RAISE insufficient_privilege;
    END;
  ELSIF p_bucket='class-videos' THEN
    SELECT id,member_id INTO item,subject FROM public.class_videos WHERE storage_path=p_path LIMIT 1;
  ELSIF p_bucket='body-photos' THEN
    -- 원본 주소나 코멘트는 이력에 남기지 않고 요청자가 읽을 수 있는 기록만 연결한다.
    SELECT id,member_id INTO item,subject FROM public.body_assessments
      WHERE p_path IN (photos->>'front',photos->>'side',photos->>'back') LIMIT 1;
  END IF;
  IF item IS NULL THEN RAISE insufficient_privilege; END IF;
  PERFORM center_ops.record_media(p_bucket,item,subject,peer);
END;
$$;

-- 일반 작업 중 이력이 수정되거나 비워지면 이전 백업과 대조할 수 없어 변경 자체를 거부한다.
CREATE OR REPLACE FUNCTION center_ops.protect_history() RETURNS trigger
LANGUAGE plpgsql SET search_path='' AS $$
BEGIN
  RAISE insufficient_privilege USING MESSAGE='업무 이력은 추가만 허용합니다.';
END;
$$;
DROP TRIGGER IF EXISTS preserve_history ON center_ops.staff_access;
CREATE TRIGGER preserve_history BEFORE UPDATE OR DELETE OR TRUNCATE ON center_ops.staff_access
  FOR EACH STATEMENT EXECUTE FUNCTION center_ops.protect_history();

-- 엑셀 저장창은 사용자가 취소할 수 있으므로 요청 시점까지만 증명한다.
CREATE OR REPLACE FUNCTION public.record_center_export(p_center uuid,p_report text,p_start date)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
BEGIN
  PERFORM private.require_center_manager(p_center);
  IF NOT center_ops.documents_ready() OR p_report IS NULL OR p_report NOT IN ('monthly','ai_usage')
     OR p_start IS NULL OR NOT isfinite(p_start) THEN
    RAISE SQLSTATE '22023' USING MESSAGE='보고서 종류와 기간을 확인하세요.';
  END IF;
  INSERT INTO center_ops.staff_access(actor_id,center_id,source_ip,action,resource,report_start)
    VALUES(auth.uid(),p_center,center_ops.request_ip(),'내보내기 요청',p_report,p_start);
END;
$$;
REVOKE ALL ON FUNCTION public.record_center_export(uuid,text,date) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.record_center_export(uuid,text,date) TO authenticated;

REVOKE ALL ON ALL FUNCTIONS IN SCHEMA center_ops FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON FUNCTION public.record_center_media(text,text,uuid) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.record_center_media(text,text,uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION center_ops.record_media(text,uuid,uuid,uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION center_ops.documents_ready(),center_ops.record_card(uuid,boolean) TO authenticated;
-- PostgREST는 익명·서비스 요청도 같은 진입점을 통과한다. 내부에서 역할을 다시 검사한다.
GRANT USAGE ON SCHEMA center_ops TO anon,service_role;
GRANT EXECUTE ON FUNCTION center_ops.check_request() TO anon,authenticated,service_role;
REVOKE ALL ON FUNCTION public.center_member_cards(uuid) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.center_member_cards(uuid) TO authenticated;
ALTER ROLE authenticator SET pgrst.db_pre_request='center_ops.check_request';
NOTIFY pgrst,'reload config';
NOTIFY pgrst,'reload schema';
COMMIT;
