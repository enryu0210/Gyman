-- 새 담당자를 고를 때 기존 수업과의 충돌과 근무표 예외를 구별해서 안내한다.
-- 미리보기는 예약을 선점하지 않는다. 최종 판정은 0050의 잠금과 0044의 겹침 제약이 담당한다.
BEGIN;
SET LOCAL lock_timeout = '5s';

CREATE OR REPLACE FUNCTION public.center_handover_schedule(
  p_center_id uuid, p_member_id uuid, p_previous_id uuid, p_next_id uuid, p_revision text
) RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $$
DECLARE
  summary jsonb;
BEGIN
  PERFORM private.require_center_manager(p_center_id);
  IF p_previous_id=p_next_id OR NOT EXISTS (
    SELECT 1 FROM public.member_profiles m
    JOIN public.trainer_profiles t ON t.user_id=coalesce(m.assigned_trainer_id,m.created_by_trainer_id)
    WHERE m.id=p_member_id AND m.center_id=p_center_id AND m.deleted_at IS NULL
      AND t.user_id=p_previous_id AND t.center_id=p_center_id
  ) OR NOT EXISTS (
    SELECT 1 FROM public.trainer_profiles WHERE user_id=p_next_id AND center_id=p_center_id AND deleted_at IS NULL
  ) THEN
    RAISE SQLSTATE 'PT403' USING MESSAGE='회원과 담당 트레이너의 소속과 활동 상태를 다시 확인해 주세요.';
  END IF;

  summary := private.handover_summary(p_member_id);
  IF summary->>'revision' IS DISTINCT FROM p_revision OR (summary->>'mixed')::boolean THEN
    RAISE SQLSTATE 'PT409' USING MESSAGE='계약이나 예약이 변경됐습니다. 목록을 다시 확인해 주세요.';
  END IF;

  -- 0044의 예약 구간은 한국에서 입력한 시각을 그대로 담고 있다. 시간대를 다시 더하지 않는다.
  -- 다른 회원의 이름이나 예약 내용은 내려보내지 않는다.
  RETURN (
    WITH appointments AS (
      SELECT b.occupied_at, lower(b.occupied_at) AS starts
      FROM private.booking_slots b JOIN public.pt_contracts c ON c.id=b.contract_id
      WHERE b.member_id=p_member_id AND b.trainer_id=p_previous_id AND c.deleted_at IS NULL
    ), checked AS (
      SELECT a.starts, CASE
        WHEN EXISTS (SELECT 1 FROM private.booking_slots other
          WHERE other.trainer_id=p_next_id AND other.occupied_at && a.occupied_at) THEN 'conflict'
        WHEN a.starts<=statement_timestamp() AT TIME ZONE 'Asia/Seoul' THEN 'elapsed'
        WHEN EXISTS (SELECT 1 FROM public.trainer_days_off d
          WHERE d.trainer_id=p_next_id AND d.day_off=a.starts::date) THEN 'outside'
        WHEN h.weekday IS NULL THEN 'unknown'
        WHEN h.start_minute IS NULL OR a.starts < a.starts::date + make_interval(mins=>h.start_minute)
          OR upper(a.occupied_at) > a.starts::date + make_interval(mins=>h.end_minute)
          OR (h.break_start IS NOT NULL AND a.occupied_at && tsrange(
            a.starts::date + make_interval(mins=>h.break_start),
            a.starts::date + make_interval(mins=>h.break_end),'[)')) THEN 'outside'
        ELSE 'ok' END AS status
      FROM appointments a LEFT JOIN public.trainer_working_hours h
        ON h.trainer_id=p_next_id AND h.weekday=extract(isodow FROM a.starts)
    )
    SELECT jsonb_build_object('total',count(*),'warnings',coalesce(
      jsonb_agg(jsonb_build_object('time',to_char(starts,'YYYY-MM-DD HH24:MI'),'status',status)
                ORDER BY starts) FILTER (WHERE status<>'ok'),'[]'::jsonb))
    FROM checked
  );
END
$$;

REVOKE ALL ON FUNCTION public.center_handover_schedule(uuid,uuid,uuid,uuid,text) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.center_handover_schedule(uuid,uuid,uuid,uuid,text) TO authenticated;
NOTIFY pgrst, 'reload schema';
COMMIT;
