-- 실제 파기 작업은 끄지 않고 시각과 건수만 바꿔 장애·복구를 재현한다.
BEGIN;
DO $$
DECLARE
  now_at timestamptz:=now();
  first_alert jsonb;
  next_alert jsonb;
  actor uuid:=gen_random_uuid();
BEGIN
  -- 실제 웹 API와 동일하게 조건 없는 갱신이 차단되는 환경에서도 검사한다.
  UPDATE private.retention_alert SET started_at=NULL,recovered_at=NULL WHERE singleton;
  IF has_function_privilege('authenticated','private.check_retention_health()','execute')
    OR has_function_privilege('anon','public.ai_retention_health()','execute')
    OR has_table_privilege('authenticated','private.retention_alert','select')
    THEN RAISE EXCEPTION '운영자 외 접근 가능'; END IF;
  first_alert:=private.record_retention_health(now_at,now_at-interval '10 minutes',0,0);
  next_alert:=private.record_retention_health(now_at+interval '5 minutes',NULL,1,1);
  IF first_alert->>'delayed'<>'true' OR first_alert->>'started_at' IS NULL
    OR first_alert->>'started_at' IS DISTINCT FROM next_alert->>'started_at'
    THEN RAISE EXCEPTION '지연 알림 중복 또는 누락'; END IF;
  first_alert:=private.record_retention_health(now_at+interval '6 minutes',now_at,0,0);
  next_alert:=private.record_retention_health(now_at+interval '7 minutes',now_at,0,0);
  IF first_alert->>'recovered_at' IS NULL OR first_alert->>'recovered_at' IS DISTINCT FROM next_alert->>'recovered_at'
    THEN RAISE EXCEPTION '복구 중복 또는 누락'; END IF;
  IF private.record_retention_health(now_at,now_at,0,1)->>'recovered_at' IS NOT NULL
    THEN RAISE EXCEPTION '탈퇴 잔존 누락'; END IF;
  PERFORM private.record_retention_health(now_at,now_at,0,0);
  IF private.record_retention_health(now_at,now_at,1,0)->>'recovered_at' IS NOT NULL
    THEN RAISE EXCEPTION '만료 잔존 누락'; END IF;

  INSERT INTO auth.users(id) VALUES(actor);
  PERFORM set_config('request.jwt.claim.sub',actor::text,true);
  SET LOCAL ROLE authenticated;
  BEGIN
    PERFORM public.ai_retention_health();
    RAISE EXCEPTION '일반 사용자에게 운영 정보 공개';
  EXCEPTION WHEN insufficient_privilege THEN NULL; END;
  RESET ROLE;
  INSERT INTO public.admin_profiles(user_id,name,is_service_operator) VALUES(actor,'격리 운영자',true);
  SET LOCAL ROLE authenticated;
  IF NOT public.ai_retention_health() ? 'checked_at' THEN RAISE EXCEPTION '운영자 조회 실패'; END IF;
END;
$$;
ROLLBACK;
