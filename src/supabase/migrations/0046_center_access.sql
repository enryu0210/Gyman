-- 센터 관리자에게는 자기 센터 업무만 위임한다. 서비스 운영 권한은 서버에서만 부여한다.
BEGIN;
SET LOCAL lock_timeout = '5s';
CREATE SCHEMA IF NOT EXISTS private;

-- 호출자가 비어 있는 검색 경로를 쓰더라도 기존 역할 함수가 같은 테이블을 보도록 고정한다.
ALTER FUNCTION public.current_user_role() SET search_path = pg_catalog, public, pg_temp;
ALTER FUNCTION public.current_member_profile_id() SET search_path = pg_catalog, public, pg_temp;
ALTER FUNCTION public.current_admin_center_id() SET search_path = pg_catalog, public, pg_temp;
ALTER FUNCTION public.is_member_of_trainer(uuid) SET search_path = pg_catalog, public, pg_temp;

ALTER TABLE public.admin_profiles
  ADD COLUMN IF NOT EXISTS is_service_operator boolean NOT NULL DEFAULT false;
REVOKE INSERT, UPDATE, DELETE ON public.admin_profiles FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION private.is_service_operator() RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$
  SELECT EXISTS (
    SELECT 1 FROM public.admin_profiles
    WHERE user_id = auth.uid() AND deleted_at IS NULL AND is_service_operator
  )
$$;

-- 겸직 계정은 앱 역할과 같은 우선순위로 소속을 결정한다. 미연결 계정은 NULL이다.
CREATE OR REPLACE FUNCTION private.inquiry_center() RETURNS uuid
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$
  SELECT CASE public.current_user_role()
    WHEN 'trainer' THEN (SELECT center_id FROM public.trainer_profiles WHERE user_id = auth.uid())
    WHEN 'admin' THEN public.current_admin_center_id()
    WHEN 'member' THEN (SELECT center_id FROM public.member_profiles WHERE id = public.current_member_profile_id())
  END
$$;

REVOKE ALL ON FUNCTION private.inquiry_center(), private.is_service_operator() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION private.inquiry_center(), private.is_service_operator() TO authenticated;

-- 과거 문의는 당시 소속을 증명할 수 없다. 현재 센터로 추정해 일괄 공개하지 않는다.
ALTER TABLE public.support_inquiries
  ADD COLUMN IF NOT EXISTS center_id uuid REFERENCES public.centers(id) ON DELETE SET NULL;
CREATE INDEX IF NOT EXISTS support_center_status
  ON public.support_inquiries(center_id, status, created_at DESC);

CREATE OR REPLACE FUNCTION private.route_inquiry() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
BEGIN
  IF TG_OP = 'INSERT' THEN
    IF auth.uid() IS NOT NULL THEN
      NEW.center_id := private.inquiry_center();
      NEW.role := public.current_user_role()::text;
      NEW.status := 'open';
      NEW.handled_at := NULL;
      NEW.created_at := now();
    END IF;
  ELSE
    -- 구버전 클라이언트도 처리 시각을 보내므로 허용하되 서버 시각만 기록한다.
    NEW.handled_at := now();
  END IF;
  RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION private.route_inquiry() FROM PUBLIC, anon, authenticated;
DROP TRIGGER IF EXISTS route_inquiry ON public.support_inquiries;
CREATE TRIGGER route_inquiry BEFORE INSERT OR UPDATE OF status, handled_at
  ON public.support_inquiries FOR EACH ROW EXECUTE FUNCTION private.route_inquiry();

-- 행 정책과 별개로 본문·작성자·소속 수정은 컬럼 권한에서 차단한다.
REVOKE ALL ON public.support_inquiries FROM PUBLIC, anon, authenticated;
GRANT SELECT, INSERT (user_id, role, message, app_version), UPDATE (status, handled_at)
  ON public.support_inquiries TO authenticated;

-- 관리자의 개인 문의가 담당 범위를 벗어나면 관리자용 목록·배지에도 섞이지 않게 한다.
DROP POLICY IF EXISTS support_select_own ON public.support_inquiries;
CREATE POLICY support_select_own ON public.support_inquiries FOR SELECT TO authenticated
  USING (user_id = (SELECT auth.uid()) AND NOT EXISTS (
    SELECT 1 FROM public.admin_profiles WHERE user_id = (SELECT auth.uid()) AND deleted_at IS NULL
  ));
DROP POLICY IF EXISTS support_admin_read ON public.support_inquiries;
CREATE POLICY support_admin_read ON public.support_inquiries FOR SELECT TO authenticated
  USING (center_id = (SELECT public.current_admin_center_id()) OR (SELECT private.is_service_operator()));
DROP POLICY IF EXISTS support_admin_update ON public.support_inquiries;
CREATE POLICY support_admin_update ON public.support_inquiries FOR UPDATE TO authenticated
  USING (status = 'open' AND (
    center_id = (SELECT public.current_admin_center_id()) OR (SELECT private.is_service_operator())
  ))
  WITH CHECK (status = 'handled' AND (
    center_id = (SELECT public.current_admin_center_id()) OR (SELECT private.is_service_operator())
  ));

-- 탈퇴 사유는 서비스 운영용이다. 센터 관리자로는 어느 센터의 사유도 읽지 못한다.
DROP POLICY IF EXISTS deletion_admin_read ON public.account_deletion_logs;
CREATE POLICY deletion_admin_read ON public.account_deletion_logs FOR SELECT TO authenticated
  USING ((SELECT private.is_service_operator()));

-- 기존의 허용 정책은 OR로 합쳐져 '회원 아님'만으로 다른 사람의 메모까지 허용했다.
-- 작성자만 허용하는 notes_owner_rw는 그대로 유지한다.
DROP POLICY IF EXISTS notes_member_deny ON public.member_notes;

DROP POLICY IF EXISTS centers_authenticated_read ON public.centers;
CREATE POLICY centers_authenticated_read ON public.centers FOR SELECT TO authenticated
  USING (id = (SELECT private.inquiry_center()) OR id = (SELECT public.current_admin_center_id()));

-- 클라이언트는 트레이너 자격을 만들거나 소속을 바꾸지 못한다. 방해금지 설정은 유지한다.
REVOKE INSERT, UPDATE, DELETE ON public.trainer_profiles FROM PUBLIC, anon, authenticated;
GRANT UPDATE (name, phone, bio, dnd_enabled, dnd_start, dnd_end)
  ON public.trainer_profiles TO authenticated;
REVOKE UPDATE, DELETE ON public.member_profiles FROM PUBLIC, anon, authenticated;
GRANT UPDATE (name, phone, birth_date, goal, experience, injury_history, body_features,
              lifestyle, available_times, ai_consent, ai_consent_member_optout,
              offline_consent_confirmed_at, deleted_at)
  ON public.member_profiles TO authenticated;

-- 회원 연결은 이미 초대 코드 전용 RPC를 사용한다. 앱에서 타인의 계정이나 센터를 지정할 수 없다.
DROP POLICY IF EXISTS member_self_rw ON public.member_profiles;
DROP POLICY IF EXISTS member_self_read ON public.member_profiles;
DROP POLICY IF EXISTS member_self_update ON public.member_profiles;
CREATE POLICY member_self_read ON public.member_profiles FOR SELECT TO authenticated
  USING (user_id = (SELECT auth.uid()) AND deleted_at IS NULL);
CREATE POLICY member_self_update ON public.member_profiles FOR UPDATE TO authenticated
  USING (user_id = (SELECT auth.uid()) AND deleted_at IS NULL)
  WITH CHECK (user_id = (SELECT auth.uid()) AND deleted_at IS NULL);
DROP POLICY IF EXISTS member_insert_scope ON public.member_profiles;
CREATE POLICY member_insert_scope ON public.member_profiles AS RESTRICTIVE FOR INSERT TO authenticated
  WITH CHECK (
    public.current_user_role() = 'trainer' AND user_id IS NULL
    AND created_by_trainer_id = (SELECT auth.uid())
    AND center_id IS NOT DISTINCT FROM (SELECT private.inquiry_center())
  );

-- 회원 본인은 AI 설정에서 거부 여부만 변경한다. 담당자 기록과 초대 정보는 관리 대상이다.
CREATE OR REPLACE FUNCTION private.guard_member_changes() RETURNS trigger
LANGUAGE plpgsql SET search_path = '' AS $$
BEGIN
  IF OLD.user_id = auth.uid()
     AND (to_jsonb(NEW) - 'ai_consent_member_optout' - 'ai_consent_effective')
        IS DISTINCT FROM (to_jsonb(OLD) - 'ai_consent_member_optout' - 'ai_consent_effective') THEN
    RAISE EXCEPTION '회원 정보는 담당 트레이너가 변경합니다.' USING ERRCODE = '42501';
  END IF;
  RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION private.guard_member_changes() FROM PUBLIC, anon, authenticated;
DROP TRIGGER IF EXISTS guard_member_changes ON public.member_profiles;
CREATE TRIGGER guard_member_changes BEFORE UPDATE ON public.member_profiles
  FOR EACH ROW EXECUTE FUNCTION private.guard_member_changes();

-- 계약을 스스로 생성해 다른 센터 회원의 담당자 권한을 얻지 못하도록 신규 연결 시점에 확인한다.
CREATE OR REPLACE FUNCTION private.check_contract_center() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
BEGIN
  IF auth.uid() IS NOT NULL AND NOT EXISTS (
    SELECT 1 FROM public.trainer_profiles t JOIN public.member_profiles m
      ON t.center_id IS NOT DISTINCT FROM m.center_id
    WHERE t.user_id = NEW.trainer_id AND t.deleted_at IS NULL AND m.id = NEW.member_id
      AND m.deleted_at IS NULL AND (t.center_id IS NOT NULL OR m.created_by_trainer_id = t.user_id)
      AND (NEW.center_id IS NULL OR NEW.center_id = t.center_id)
  ) THEN
    RAISE EXCEPTION '회원과 담당 트레이너의 소속을 확인해 주세요.' USING ERRCODE = '42501';
  END IF;
  RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION private.check_contract_center() FROM PUBLIC, anon, authenticated;
DROP TRIGGER IF EXISTS contract_center_guard ON public.pt_contracts;
CREATE TRIGGER contract_center_guard BEFORE INSERT OR UPDATE OF trainer_id, member_id, center_id
  ON public.pt_contracts FOR EACH ROW EXECUTE FUNCTION private.check_contract_center();

-- 겸직 트레이너가 다른 지점에서 담당하는 개인 계약을 센터 매출에 섞지 않는다.
CREATE OR REPLACE VIEW public.v_admin_contract_overview WITH (security_invoker = true) AS
SELECT c.id AS contract_id, c.member_id, m.name AS member_name, m.center_id,
       c.trainer_id, t.name AS trainer_name,
       vc.total_sessions, vc.used_sessions, vc.remaining_sessions,
       c.start_date, c.end_date, c.price,
       (SELECT count(*) FROM public.sessions s WHERE s.contract_id = c.id AND s.status = 'done') AS done_count,
       (SELECT count(*) FROM public.sessions s WHERE s.contract_id = c.id AND s.status = 'no_show') AS no_show_count
FROM public.pt_contracts c
JOIN public.member_profiles m ON m.id = c.member_id
LEFT JOIN public.trainer_profiles t ON t.user_id = c.trainer_id
JOIN public.v_contract_status vc ON vc.contract_id = c.id
WHERE c.deleted_at IS NULL AND m.center_id = (SELECT public.current_admin_center_id());

COMMIT;
