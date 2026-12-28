-- 보관소 관리자용 읽기 전용 집계. 늦게 복사한 행도 최초 업무 시각으로 분류한다.
BEGIN READ ONLY;
SET LOCAL timezone='Asia/Seoul';
WITH history AS (
  SELECT (payload->>'recorded_at')::timestamptz AS occurred FROM gyman_vault.events
)
SELECT count(*) AS total,
       count(*) FILTER (WHERE isfinite(occurred) AND occurred + interval '2 years' <= now()) AS review_due,
       count(*) FILTER (WHERE occurred IS NULL OR NOT isfinite(occurred) OR occurred > now()) AS invalid_time
FROM history;
COMMIT;
