-- 운영 담당자가 별도 권한으로 수행하는 읽기 전용 집계다. 앱 사용자에게 이력 읽기 권한을 주지 않는다.
BEGIN READ ONLY;

-- 시각이나 건수를 비교할 때는 한국 날짜를 쓴다. 내보내기는 저장창을 열기 직전의 요청 건수다.
SELECT (recorded_at AT TIME ZONE 'Asia/Seoul')::date AS day,action,resource,
       count(*) AS events,count(DISTINCT actor_id) AS actors,
       count(*) FILTER(WHERE source_ip IS NULL) AS missing_ip,
       count(*) FILTER(WHERE member_id IS NULL AND action<>'내보내기 요청') AS missing_member
  FROM center_ops.staff_access
  WHERE recorded_at>=((now() AT TIME ZONE 'Asia/Seoul')::date-30)::timestamp AT TIME ZONE 'Asia/Seoul'
  GROUP BY 1,2,3 ORDER BY 1 DESC,2,3;

-- 신규 테이블이 생길 때 로그인과 동의 검사가 빠지지 않았는지도 검토한다.
SELECT t.schemaname,t.tablename AS needs_policy_review
  FROM pg_tables t
  WHERE ((t.schemaname='public' AND t.tablename<>'user_consents')
     OR (t.schemaname='storage' AND t.tablename='objects'))
    AND (SELECT count(DISTINCT p.policyname) FROM pg_policies p WHERE p.tablename=t.tablename
      AND p.schemaname=t.schemaname AND p.policyname IN ('center_documents','gyman_verified_session')
      AND p.permissive='RESTRICTIVE')<>2;

SELECT EXISTS (SELECT FROM pg_db_role_setting,unnest(setconfig) option
    WHERE setrole='authenticator'::regrole AND option='pgrst.db_pre_request=center_ops.check_request') AS hook_configured,
  NOT has_table_privilege('authenticated','center_ops.staff_access','SELECT,INSERT,UPDATE,DELETE,TRUNCATE') AS isolated,
  (SELECT count(*) FROM pg_trigger WHERE tgname='staff_change' AND tgenabled='O') AS write_triggers,
  EXISTS (SELECT 1 FROM pg_trigger WHERE tgname='preserve_history' AND tgenabled='O'
    AND tgrelid='center_ops.staff_access'::regclass) AS history_protected,
  (SELECT count(*) FROM public.user_consents
    WHERE (terms_version,privacy_version) IS DISTINCT FROM ('2026-12-17','2026-12-24.center.3')) AS needs_confirmation;
-- 이상 징후는 발생 횟수만 집계한다. 개인 식별자를 출력하지 않는다.
SELECT kind, count(*) AS alerts FROM private.security_alerts
 WHERE created_at>now()-interval '30 days' GROUP BY kind ORDER BY kind;
SELECT tgname,tgenabled FROM pg_trigger WHERE tgname IN ('gyman_login_event','gyman_watch_activity');
ROLLBACK;
