-- 운영 점검용 읽기 전용 집계. 원문, 오류 메시지, 사용자 식별자, 작업 명령은 반환하지 않는다.
-- 30일과 90일은 분포를 비교하는 구간이며 확정한 보유 기간이 아니다. pg_cron 설치 환경에서 실행한다.
WITH notices AS (
  SELECT n.created_at, n.status, n.ai_prompt_snapshot IS NOT NULL AS has_input,
         n.ai_original_content IS NOT NULL AS has_original, m.deleted_at IS NOT NULL AS left_service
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
       (SELECT count(*) FROM public.ai_call_logs) AS call_logs,
       (SELECT count(error) FROM public.ai_call_logs) AS logs_with_error,
       (SELECT count(*) FROM public.ai_call_logs WHERE created_at < now()-interval '90 days') AS logs_over_90_days,
       (SELECT count(*) FROM cron.job WHERE active) AS active_jobs,
       (SELECT count(*) FROM cron.job WHERE active AND command ~*
         'outgoing_notifications|ai_call_logs|ai_prompt_snapshot|ai_original_content|purge|retention|cleanup|prune') AS possible_jobs,
       has_column_privilege('authenticated','public.outgoing_notifications','ai_prompt_snapshot','select') AS input_readable,
       has_column_privilege('authenticated','public.outgoing_notifications','ai_original_content','select') AS original_readable
FROM inputs;
