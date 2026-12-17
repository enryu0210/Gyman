-- 0045의 조회 RPC와 신청 트리거가 같은 후보 계산을 사용한다.
-- 근무표 변경은 새 신청에만 반영하고, 이미 잡힌 수업을 취소하지 않는다.
BEGIN;
SET LOCAL lock_timeout = '5s';

-- 주간 근무표와 함께 한 번에 저장하도록 같은 행에 요일별 휴게 구간을 둔다.
ALTER TABLE public.trainer_working_hours
  ADD COLUMN IF NOT EXISTS break_start smallint,
  ADD COLUMN IF NOT EXISTS break_end smallint;
ALTER TABLE public.trainer_working_hours DROP CONSTRAINT IF EXISTS working_break_valid;
ALTER TABLE public.trainer_working_hours ADD CONSTRAINT working_break_valid CHECK (
  (break_start IS NULL AND break_end IS NULL)
  OR (start_minute IS NOT NULL AND end_minute IS NOT NULL
      AND break_start IS NOT NULL AND break_end IS NOT NULL
      AND break_start >= start_minute AND break_end <= end_minute
      AND break_start % 10 = 0 AND break_end % 10 = 0 AND break_end > break_start
      AND greatest(break_start - start_minute, end_minute - break_end) >= 50)
);

-- 하루만 쉬는 경우에는 매주 반복되는 근무표를 손대지 않는다.
CREATE TABLE IF NOT EXISTS public.trainer_days_off (
  trainer_id uuid NOT NULL REFERENCES public.trainer_profiles(user_id) ON DELETE CASCADE,
  day_off date NOT NULL CHECK (isfinite(day_off)),
  PRIMARY KEY (trainer_id, day_off)
);
ALTER TABLE public.trainer_days_off ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.trainer_days_off FROM PUBLIC, anon, authenticated;
GRANT SELECT, INSERT, DELETE ON public.trainer_days_off TO authenticated;
DROP POLICY IF EXISTS trainer_days_off_owner ON public.trainer_days_off;
CREATE POLICY trainer_days_off_owner ON public.trainer_days_off
  FOR ALL TO authenticated
  USING (trainer_id = (SELECT auth.uid()) AND (SELECT public.current_user_role()) = 'trainer')
  WITH CHECK (trainer_id = (SELECT auth.uid()) AND (SELECT public.current_user_role()) = 'trainer'
      AND day_off BETWEEN (statement_timestamp() AT TIME ZONE 'Asia/Seoul')::date
                      AND (statement_timestamp() AT TIME ZONE 'Asia/Seoul')::date + 365);

CREATE OR REPLACE FUNCTION private.booking_start_minutes(p_trainer_id uuid, p_day date)
RETURNS integer[] LANGUAGE sql STABLE SET search_path = ''
AS $$
  SELECT ARRAY(
    SELECT minute_of_day
    FROM generate_series(h.start_minute, h.end_minute - 50, 10) AS minute_of_day
    WHERE p_day BETWEEN clock.korea_now::date AND clock.korea_now::date + 365
      AND p_day + make_interval(mins => minute_of_day) > clock.korea_now
      AND NOT EXISTS (
        SELECT 1 FROM public.trainer_days_off d
        WHERE d.trainer_id = p_trainer_id AND d.day_off = p_day
      )
      -- 12시부터 쉬면 12시에 끝나는 수업까지 허용한다. 시작 시각만 비교하면 일부가 겹친다.
      AND (h.break_start IS NULL OR minute_of_day + 50 <= h.break_start OR minute_of_day >= h.break_end)
    ORDER BY minute_of_day
  )
  FROM public.trainer_working_hours h
  CROSS JOIN (SELECT statement_timestamp() AT TIME ZONE 'Asia/Seoul' AS korea_now) clock
  WHERE h.trainer_id = p_trainer_id AND h.weekday = extract(isodow FROM p_day);
$$;
REVOKE ALL ON FUNCTION private.booking_start_minutes(uuid, date) FROM PUBLIC, anon, authenticated;

NOTIFY pgrst, 'reload schema';
COMMIT;
