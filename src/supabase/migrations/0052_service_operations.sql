-- 0046의 운영자 표시를 사용한다. 예약·인수인계 변경과 독립적으로 적용할 수 있다.
BEGIN;
SET LOCAL lock_timeout = '5s';

-- 다른 센터의 개인정보를 볼 수 있는 계정에는 센터 관리 권한을 겸하게 하지 않는다.
-- 기존 데이터가 충돌하면 배정을 임의로 바꾸지 않고 전체 작업을 중단한다.
ALTER TABLE public.admin_profiles DROP CONSTRAINT IF EXISTS operator_without_center;
ALTER TABLE public.admin_profiles ADD CONSTRAINT operator_without_center
  CHECK (NOT is_service_operator OR center_id IS NULL);

CREATE OR REPLACE FUNCTION private.is_service_operator() RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$
  SELECT EXISTS (
    SELECT 1 FROM public.admin_profiles a
    WHERE a.user_id = auth.uid() AND a.deleted_at IS NULL
      AND a.is_service_operator AND a.center_id IS NULL
      AND NOT EXISTS (SELECT 1 FROM public.trainer_profiles t
                      WHERE t.user_id = a.user_id AND t.deleted_at IS NULL)
      AND NOT EXISTS (SELECT 1 FROM public.member_profiles m
                      WHERE m.user_id = a.user_id AND m.deleted_at IS NULL)
  )
$$;
REVOKE ALL ON FUNCTION private.is_service_operator() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION private.is_service_operator() TO authenticated;

-- 탈퇴 사유 확인에는 계정 식별자와 역할이 필요 없다. 센터 관리자는 자기 센터 규정만 수정한다.
REVOKE ALL ON public.account_deletion_logs FROM PUBLIC, anon, authenticated;
GRANT SELECT (reason, detail, created_at) ON public.account_deletion_logs TO authenticated;
REVOKE INSERT, UPDATE, DELETE ON public.centers FROM PUBLIC, anon, authenticated;
GRANT UPDATE (rules) ON public.centers TO authenticated;

-- 운영 정보는 센터의 회원·계약·수업 데이터와 분리한다. 앱에서는 검증된 함수만 호출한다.
CREATE TABLE IF NOT EXISTS private.service_subscription_events (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  center_id uuid NOT NULL REFERENCES public.centers(id),
  subscription text NOT NULL CHECK (subscription IN ('trial','active','paused','ended')),
  payment text NOT NULL CHECK (payment IN ('unbilled','pending','paid','overdue')),
  recorded_at timestamptz NOT NULL DEFAULT now(),
  recorded_by uuid NOT NULL DEFAULT auth.uid()
);
CREATE INDEX IF NOT EXISTS service_events_latest
  ON private.service_subscription_events(center_id, id DESC);

CREATE TABLE IF NOT EXISTS private.service_incidents (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  title text NOT NULL CHECK (length(btrim(title)) BETWEEN 1 AND 120),
  opened_at timestamptz NOT NULL DEFAULT now(),
  opened_by uuid NOT NULL DEFAULT auth.uid(),
  resolved_at timestamptz,
  resolved_by uuid,
  CHECK ((resolved_at IS NULL) = (resolved_by IS NULL))
);

ALTER TABLE private.service_subscription_events ENABLE ROW LEVEL SECURITY;
ALTER TABLE private.service_incidents ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON private.service_subscription_events, private.service_incidents
  FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION private.require_service_operator() RETURNS void
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' AS $$
BEGIN
  IF NOT private.is_service_operator() THEN
    RAISE EXCEPTION '서비스 운영자 권한이 필요합니다.' USING ERRCODE = '42501';
  END IF;
END
$$;
REVOKE ALL ON FUNCTION private.require_service_operator() FROM PUBLIC, anon, authenticated;

-- 전체 센터의 이름과 서비스 이용 상태만 가져온다. 센터별 회원이나 매출은 반환하지 않는다.
CREATE OR REPLACE FUNCTION public.operator_overview() RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' AS $$
BEGIN
  PERFORM private.require_service_operator();
  RETURN jsonb_build_object(
    'centers', (SELECT coalesce(jsonb_agg(c ORDER BY c.name, c.id), '[]'::jsonb)
      FROM (
        SELECT s.id, s.name, e.subscription, e.payment, e.id AS revision, e.recorded_at
        FROM public.centers s
        LEFT JOIN LATERAL (
          SELECT id, subscription, payment, recorded_at FROM private.service_subscription_events
          WHERE center_id = s.id ORDER BY id DESC LIMIT 1
        ) e ON true
        WHERE s.deleted_at IS NULL
      ) c),
    'incidents', (SELECT coalesce(jsonb_agg(i ORDER BY i.resolved_at DESC NULLS FIRST, i.opened_at DESC), '[]'::jsonb)
      FROM (
        SELECT id, title, opened_at, resolved_at FROM private.service_incidents WHERE resolved_at IS NULL
        UNION ALL
        (SELECT id, title, opened_at, resolved_at FROM private.service_incidents
          WHERE resolved_at IS NOT NULL ORDER BY resolved_at DESC LIMIT 20)
      ) i),
    'unassigned', (SELECT count(*) FROM public.support_inquiries
                   WHERE center_id IS NULL AND status = 'open')
  );
END
$$;

-- 신규 등록은 빈 센터만 생성한다. 관리자 권한 부여와 기존 센터의 규정 변경은 포함하지 않는다.
CREATE OR REPLACE FUNCTION public.operator_add_center(p_name text) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE
  new_id uuid;
  label text := btrim(p_name);
BEGIN
  PERFORM private.require_service_operator();
  IF label IS NULL OR length(label) NOT BETWEEN 1 AND 80 THEN
    RAISE EXCEPTION '센터명은 1~80자로 입력하세요.' USING ERRCODE = '22023';
  END IF;
  -- 두 운영자가 동시에 등록해도 같은 이름이 중복되지 않도록 직렬화한다.
  PERFORM pg_advisory_xact_lock(hashtext(lower(label)));
  IF EXISTS (SELECT 1 FROM public.centers WHERE deleted_at IS NULL AND lower(btrim(name)) = lower(label)) THEN
    RAISE EXCEPTION '같은 센터명이 있습니다. 지점명을 포함해 주세요.' USING ERRCODE = '23505';
  END IF;
  INSERT INTO public.centers(name) VALUES (label) RETURNING id INTO new_id;
  RETURN new_id;
END
$$;

-- 수동으로 확인한 구독·수납 이력만 남긴다. 오래된 화면이 최신 상태를 덮어쓰지 못하게 한다.
CREATE OR REPLACE FUNCTION public.operator_record_subscription(
  p_center_id uuid, p_revision bigint, p_subscription text, p_payment text
) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE latest bigint;
BEGIN
  PERFORM private.require_service_operator();
  PERFORM 1 FROM public.centers WHERE id = p_center_id AND deleted_at IS NULL FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION '유효한 센터가 아닙니다.' USING ERRCODE = '22023'; END IF;
  SELECT id INTO latest FROM private.service_subscription_events
    WHERE center_id = p_center_id ORDER BY id DESC LIMIT 1;
  IF latest IS DISTINCT FROM p_revision THEN
    RAISE EXCEPTION '구독 정보가 변경됐습니다. 다시 확인하세요.' USING ERRCODE = '40001';
  END IF;
  INSERT INTO private.service_subscription_events(center_id, subscription, payment)
    VALUES (p_center_id, p_subscription, p_payment);
END
$$;

CREATE OR REPLACE FUNCTION public.operator_report_incident(p_title text) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE new_id uuid;
BEGIN
  PERFORM private.require_service_operator();
  INSERT INTO private.service_incidents(title) VALUES (btrim(p_title)) RETURNING id INTO new_id;
  RETURN new_id;
END
$$;

CREATE OR REPLACE FUNCTION public.operator_resolve_incident(p_id uuid) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
BEGIN
  PERFORM private.require_service_operator();
  UPDATE private.service_incidents SET resolved_at = now(), resolved_by = auth.uid()
    WHERE id = p_id AND resolved_at IS NULL;
  IF NOT FOUND THEN RAISE EXCEPTION '처리할 장애가 없습니다.' USING ERRCODE = '40001'; END IF;
END
$$;

REVOKE ALL ON FUNCTION public.operator_overview(), public.operator_add_center(text),
  public.operator_record_subscription(uuid,bigint,text,text), public.operator_report_incident(text),
  public.operator_resolve_incident(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.operator_overview(), public.operator_add_center(text),
  public.operator_record_subscription(uuid,bigint,text,text), public.operator_report_incident(text),
  public.operator_resolve_incident(uuid) TO authenticated;

NOTIFY pgrst, 'reload schema';
COMMIT;
