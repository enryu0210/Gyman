-- 시험 데이터의 원문은 내보내지 않는다. 물리 백업에서 복원한 표의 모든 행과 정책을 대조한다.
BEGIN READ ONLY;
SET LOCAL timezone='UTC';
SET LOCAL search_path=pg_catalog;
SELECT format(
  'SELECT %L, count(*), encode(sha256(convert_to(coalesce(string_agg(row_hash, '''' ORDER BY row_hash), ''''), ''UTF8'')),''hex'')
     FROM (SELECT encode(sha256(convert_to(to_jsonb(t)::text,''UTF8'')),''hex'') AS row_hash FROM %I.%I t) AS hashes',
  schemaname||'.'||tablename,schemaname,tablename)
FROM pg_tables WHERE schemaname IN ('public','private','center_ops')
   OR (schemaname='auth' AND tablename IN ('users','identities','mfa_factors'))
   OR (schemaname='storage' AND tablename IN ('buckets','objects'))
ORDER BY schemaname,tablename
\gexec
SELECT 'policies',count(*),encode(sha256(convert_to(string_agg(to_jsonb(p)::text,'|' ORDER BY schemaname,tablename,policyname),'UTF8')),'hex')
 FROM pg_policies p WHERE schemaname IN ('public','private','center_ops','storage');
ROLLBACK;
