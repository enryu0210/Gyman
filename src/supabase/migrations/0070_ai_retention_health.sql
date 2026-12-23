-- 이름이나 본문 대신 최근 장애 시작과 복구 시각 한 쌍만 보존한다.
BEGIN;
SET LOCAL lock_timeout='5s';
CREATE TABLE IF NOT EXISTS private.retention_alert (
  singleton boolean PRIMARY KEY DEFAULT true CHECK(singleton),
  started_at timestamptz,
  recovered_at timestamptz
);
ALTER TABLE private.retention_alert ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON private.retention_alert FROM PUBLIC,anon,authenticated;
INSERT INTO private.retention_alert DEFAULT VALUES ON CONFLICT DO NOTHING;

-- 반복 점검과 여러 운영자의 동시 새로고침은 같은 장애를 하나로 처리한다.
CREATE OR REPLACE FUNCTION private.record_retention_health(
  checked timestamptz,last_success timestamptz,expired bigint,departed bigint
) RETURNS jsonb LANGUAGE plpgsql SET search_path='' AS $$
DECLARE
  delayed boolean := last_success IS NULL OR last_success<=checked-interval '10 minutes';
  unhealthy boolean := delayed OR expired>0 OR departed>0;
  alert private.retention_alert;
BEGIN
  SELECT * INTO STRICT alert FROM private.retention_alert FOR UPDATE;
  -- 운영자 화면의 API는 안전 갱신 모드이므로 단일 상태 행도 조건을 명시한다.
  IF unhealthy AND (alert.started_at IS NULL OR alert.recovered_at IS NOT NULL) THEN
    UPDATE private.retention_alert SET started_at=checked,recovered_at=NULL WHERE singleton RETURNING * INTO alert;
  ELSIF NOT unhealthy AND alert.started_at IS NOT NULL AND alert.recovered_at IS NULL THEN
    UPDATE private.retention_alert SET recovered_at=checked WHERE singleton RETURNING * INTO alert;
  END IF;
  RETURN jsonb_build_object('checked_at',checked,'last_success',last_success,'delayed',delayed,
    'expired',expired,'departed',departed,'started_at',alert.started_at,'recovered_at',alert.recovered_at);
END;
$$;
REVOKE ALL ON FUNCTION private.record_retention_health(timestamptz,timestamptz,bigint,bigint) FROM PUBLIC,anon,authenticated;

CREATE OR REPLACE FUNCTION private.check_retention_health()
RETURNS jsonb LANGUAGE plpgsql SET search_path='' AS $$
DECLARE
  checked timestamptz;
  last_success timestamptz;
  expired bigint;
  departed bigint;
BEGIN
  -- 예약 실행이 멈춰도 운영 화면을 열면 동일한 기준으로 직접 다시 검사한다.
  PERFORM 1 FROM private.retention_alert FOR UPDATE;
  checked := clock_timestamp();
  SELECT max(r.end_time) INTO last_success FROM cron.job j JOIN cron.job_run_details r ON r.jobid=j.jobid
   WHERE j.jobname='purge-expired-ai-records' AND j.active AND r.status='succeeded';
  -- 만료 직후 다음 파기까지의 정상 대기 시간 한 주기를 허용한다. 탈퇴에는 유예가 없다.
  WITH records AS (
    SELECT target_member_id AS member_id,created_at FROM public.outgoing_notifications
      WHERE ai_original_content IS NOT NULL OR ai_prompt_snapshot IS NOT NULL
    UNION ALL SELECT member_id,created_at FROM public.ai_call_logs
  ), classified AS (
    SELECT r.created_at, (m.user_id IS NULL AND m.deleted_at IS NOT NULL) AS gone
      FROM records r LEFT JOIN public.member_profiles m ON m.id=r.member_id
  )
  SELECT count(*) FILTER(WHERE NOT gone AND created_at<=checked-interval '720 hours 5 minutes'),
    count(*) FILTER(WHERE gone) INTO expired,departed FROM classified;
  RETURN private.record_retention_health(checked,last_success,expired,departed);
END;
$$;
REVOKE ALL ON FUNCTION private.check_retention_health() FROM PUBLIC,anon,authenticated;

CREATE OR REPLACE FUNCTION public.ai_retention_health()
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
BEGIN
  PERFORM private.require_service_operator();
  RETURN private.check_retention_health();
END;
$$;
REVOKE ALL ON FUNCTION public.ai_retention_health() FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.ai_retention_health() TO authenticated;
-- 파기와 점검이 같은 순간에 실행돼 일시적인 대기 건을 장애로 표시하지 않게 한다.
SELECT cron.schedule('monitor-ai-retention','2-59/5 * * * *','SELECT private.check_retention_health();');
COMMIT;
