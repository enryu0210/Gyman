-- 회원에게는 본인 계약으로 신청 가능한 시작 분만 제공한다.
-- 기존 신청·확정은 그대로 두고 새로운 신청부터 근무 시간을 확인한다.
BEGIN;
SET LOCAL lock_timeout = '5s';

-- 월요일은 1, 일요일은 7이다. 행이 없으면 미등록, 두 시각이 모두 NULL이면 휴무다.
-- 자정에 마치는 근무를 다음 날 0시와 구분하기 위해 분으로 저장한다.
CREATE TABLE IF NOT EXISTS public.trainer_working_hours (
  trainer_id uuid NOT NULL REFERENCES public.trainer_profiles(user_id) ON DELETE CASCADE,
  weekday smallint NOT NULL CHECK (weekday BETWEEN 1 AND 7),
  start_minute smallint,
  end_minute smallint,
  PRIMARY KEY (trainer_id, weekday),
  CHECK (
    (start_minute IS NULL AND end_minute IS NULL)
    OR (start_minute IS NOT NULL AND end_minute IS NOT NULL
        AND start_minute >= 0 AND end_minute <= 1440
        AND start_minute % 10 = 0 AND end_minute % 10 = 0
        AND end_minute - start_minute >= 50)
  )
);

ALTER TABLE public.trainer_working_hours ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.trainer_working_hours FROM PUBLIC, anon, authenticated;
GRANT SELECT, INSERT, UPDATE ON public.trainer_working_hours TO authenticated;
DROP POLICY IF EXISTS trainer_own_hours ON public.trainer_working_hours;
CREATE POLICY trainer_own_hours ON public.trainer_working_hours
  FOR ALL TO authenticated
  USING (trainer_id = (SELECT auth.uid()))
  WITH CHECK (trainer_id = (SELECT auth.uid()));

-- 조회와 저장이 같은 근무 규칙을 쓰도록 한다. 한국 시간의 날짜·시각을 그대로
-- UTC 열에 저장하는 기존 앱 규칙에 맞춰 현재 시각만 한국 시간으로 변환한다.
CREATE OR REPLACE FUNCTION private.booking_start_minutes(p_trainer_id uuid, p_day date)
RETURNS integer[] LANGUAGE sql STABLE SET search_path = ''
AS $$
  SELECT ARRAY(
    SELECT minute_of_day
    FROM generate_series(h.start_minute, h.end_minute - 50, 10) AS minute_of_day
    WHERE p_day BETWEEN clock.korea_now::date AND clock.korea_now::date + 365
      AND p_day + make_interval(mins => minute_of_day) > clock.korea_now
    ORDER BY minute_of_day
  )
  FROM public.trainer_working_hours h
  CROSS JOIN (SELECT statement_timestamp() AT TIME ZONE 'Asia/Seoul' AS korea_now) clock
  WHERE h.trainer_id = p_trainer_id AND h.weekday = extract(isodow FROM p_day);
$$;
REVOKE ALL ON FUNCTION private.booking_start_minutes(uuid, date) FROM PUBLIC, anon, authenticated;

-- 다른 회원의 예약을 읽을 권한 없이도 빈 시간만 받을 수 있어야 한다.
-- 기존 current_member_profile_id 함수가 사용하는 member_profiles는 public에 있다.
CREATE OR REPLACE FUNCTION public.member_booking_availability(p_contract_id uuid, p_day date)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
  parties record;
  candidates integer[];
  available integer[];
BEGIN
  SELECT trainer_id, member_id INTO parties
  FROM public.pt_contracts
  WHERE id = p_contract_id AND member_id = public.current_member_profile_id();
  IF NOT FOUND THEN
    RAISE SQLSTATE 'PT403' USING MESSAGE = '본인 계약으로만 조회할 수 있습니다.';
  END IF;
  IF p_day IS NULL OR NOT isfinite(p_day) THEN
    RAISE SQLSTATE 'PT400' USING MESSAGE = '날짜를 확인해 주세요.';
  END IF;

  candidates := private.booking_start_minutes(parties.trainer_id, p_day);
  -- 날짜로 예약을 자르면 전날 밤부터 이어지는 수업을 놓칠 수 있다.
  SELECT ARRAY(
    SELECT m FROM unnest(candidates) AS m
    WHERE NOT EXISTS (
      SELECT 1 FROM private.booking_slots b
      WHERE (b.trainer_id = parties.trainer_id OR b.member_id = parties.member_id)
        AND b.occupied_at && tsrange(p_day + make_interval(mins => m),
                                     p_day + make_interval(mins => m + 50), '[)')
    )
    ORDER BY m
  ) INTO available;
  RETURN jsonb_build_object('configured', candidates IS NOT NULL, 'minutes', available);
END;
$$;
REVOKE ALL ON FUNCTION public.member_booking_availability(uuid, date) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.member_booking_availability(uuid, date) TO authenticated;

-- 예전 앱이나 이미 열린 신청 창도 변경된 근무 시간을 따르게 한다.
-- 수업 겹침은 0044의 배제 제약이 동시에 들어온 신청까지 원자적으로 처리한다.
CREATE OR REPLACE FUNCTION private.check_booking_hours()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
AS $$
DECLARE
  start_at timestamp := NEW.scheduled_at AT TIME ZONE 'UTC';
  candidates integer[];
BEGIN
  IF isfinite(start_at) THEN
    SELECT private.booking_start_minutes(c.trainer_id, start_at::date)
    INTO candidates FROM public.pt_contracts c WHERE c.id = NEW.contract_id;
  END IF;
  IF candidates IS NULL OR date_trunc('minute', start_at) <> start_at
     OR NOT ((extract(hour FROM start_at) * 60 + extract(minute FROM start_at))::int
             = ANY(candidates)) THEN
    RAISE SQLSTATE 'PT422' USING MESSAGE = '지금은 신청할 수 없는 시간입니다. 가능한 시간을 다시 확인해 주세요.';
  END IF;
  RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION private.check_booking_hours() FROM PUBLIC, anon, authenticated;
DROP TRIGGER IF EXISTS check_booking_hours ON public.sessions;
CREATE TRIGGER check_booking_hours AFTER INSERT ON public.sessions
  FOR EACH ROW WHEN (NEW.status = 'requested')
  EXECUTE FUNCTION private.check_booking_hours();

NOTIFY pgrst, 'reload schema';
COMMIT;
