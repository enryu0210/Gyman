-- 운영 점검용 읽기 전용 집계. 원문, 오류 메시지, 사용자 식별자, 작업 명령은 반환하지 않는다.
-- 0067의 보유 기한은 생성 후 30일이다. 경과 건수와 5분 예약 실행 상태를 함께 확인한다.
WITH notices AS (
  SELECT n.created_at, n.status, n.ai_prompt_snapshot IS NOT NULL AS has_input,
         n.ai_original_content IS NOT NULL AS has_original, (m.user_id IS NULL AND m.deleted_at IS NOT NULL) AS left_service
  FROM public.outgoing_notifications n
  LEFT JOIN public.member_profiles m ON m.id=n.target_member_id
), inputs AS (
  SELECT * FROM notices WHERE has_input
)
SELECT (now() AT TIME ZONE 'Asia/Seoul')::date AS checked_on,
       (SELECT count(*) FROM notices) AS all_notices,
       count(*) AS saved_inputs,
       count(*) FILTER (WHERE status='sent') AS sent_inputs,
       count(*) FILTER (WHERE left_service) AS inputs_after_departure,
       min(created_at AT TIME ZONE 'Asia/Seoul')::date AS first_day,
       max(created_at AT TIME ZONE 'Asia/Seoul')::date AS last_day,
       count(*) FILTER (WHERE created_at < now()-interval '30 days') AS older_than_30_days,
       count(*) FILTER (WHERE created_at < now()-interval '90 days') AS older_than_90_days,
       (SELECT count(*) FROM notices WHERE has_original) AS originals,
       (SELECT count(*) FROM notices WHERE has_original AND created_at<=statement_timestamp()-interval '720 hours') AS expired_originals,
       (SELECT count(*) FROM notices WHERE has_original AND left_service) AS originals_after_departure,
       (SELECT count(*) FROM public.ai_call_logs) AS call_logs,
       (SELECT count(*) FROM public.ai_call_logs WHERE created_at<=statement_timestamp()-interval '720 hours') AS expired_logs,
       (SELECT count(*) FROM public.ai_call_logs l JOIN public.member_profiles m ON m.id=l.member_id
          WHERE m.user_id IS NULL AND m.deleted_at IS NOT NULL) AS logs_after_departure,
       (SELECT count(error) FROM public.ai_call_logs) AS logs_with_error,
       (SELECT count(*) FROM public.ai_call_logs WHERE created_at < now()-interval '90 days') AS logs_over_90_days,
       (SELECT count(*) FROM cron.job WHERE active) AS active_jobs,
       (SELECT count(*) FROM cron.job WHERE active AND jobname='purge-expired-ai-records'
          AND schedule='*/5 * * * *' AND command='SELECT private.purge_expired_ai_records();') AS retention_jobs,
       (SELECT r.status FROM cron.job_run_details r JOIN cron.job j ON j.jobid=r.jobid
          WHERE j.jobname='purge-expired-ai-records' ORDER BY r.start_time DESC LIMIT 1) AS last_run_status,
       (SELECT max(r.end_time) FROM cron.job_run_details r JOIN cron.job j ON j.jobid=r.jobid
          WHERE j.jobname='purge-expired-ai-records' AND r.status='succeeded') AS last_success,
       has_column_privilege('authenticated','public.outgoing_notifications','ai_prompt_snapshot','select') AS input_readable,
       has_column_privilege('authenticated','public.outgoing_notifications','ai_original_content','select') AS original_readable
FROM inputs;
