-- 격리 DB에서만 실행한다. 시각과 요청 수를 가정한 뒤 모든 변경을 되돌린다.
BEGIN;
DO $$
DECLARE
  coach uuid := gen_random_uuid();
  customer uuid := gen_random_uuid();
  member uuid := gen_random_uuid();
  instant timestamptz := '2026-03-08 08:00:00+00';
  reservation jsonb;
  other jsonb;
  current_quota jsonb;
BEGIN
  IF has_function_privilege('anon','public.ai_quota_status()','execute')
    OR has_function_privilege('authenticated','public.reserve_ai_generation(text,uuid,uuid,boolean)','execute')
    OR has_function_privilege('authenticated','public.finish_ai_generation(uuid,uuid,text)','execute')
    OR has_table_privilege('authenticated','private.ai_request_guard','select')
    OR NOT has_function_privilege('service_role','public.reserve_ai_generation(text,uuid,uuid,boolean)','execute')
    OR NOT EXISTS(SELECT 1 FROM cron.job WHERE jobname='gyman-ai-quota-cleanup' AND active)
    THEN RAISE EXCEPTION '한도 관리 권한 또는 예약 오류'; END IF;
  TRUNCATE private.ai_attempts, private.ai_request_guard;
  UPDATE private.ai_budget SET blocked_until=NULL;
  INSERT INTO auth.users(id) VALUES(coach),(customer);
  INSERT INTO public.trainer_profiles(user_id,name) VALUES(coach,'담당');
  INSERT INTO public.member_profiles(id,user_id,name,created_by_trainer_id)
    VALUES(member,customer,'회원',coach);
  PERFORM set_config('request.jwt.claim.sub',coach::text,true);
  IF (public.ai_quota_status()->>'remaining')::int<>20 THEN RAISE EXCEPTION '공용 한도 오류'; END IF;

  -- 태평양 자정을 지난 직후에도 직전 60초의 제한은 살아 있어야 한다.
  INSERT INTO private.ai_attempts SELECT instant-interval '10 seconds' FROM generate_series(1,5);
  current_quota := private.ai_capacity(instant);
  IF current_quota->>'remaining'<>'20' OR current_quota->>'retryAt' IS NULL
    OR (current_quota->>'resetsAt')::timestamptz <> '2026-03-09 07:00:00+00'
    OR private.ai_capacity(instant+interval '50 seconds')->>'retryAt' IS NOT NULL
    OR (private.ai_capacity('2026-11-01 07:00+00')->>'resetsAt')::timestamptz <> '2026-11-02 08:00+00'
    THEN RAISE EXCEPTION '자정, 일광 절약 시간 또는 분당 경계 오류'; END IF;
  TRUNCATE private.ai_attempts;
  reservation := public.reserve_ai_generation(repeat('a',64),member,coach,false);
  other := public.reserve_ai_generation(repeat('a',64),member,coach,false);
  IF other->>'state'<>'busy' OR (SELECT count(*) FROM private.ai_attempts)<>1 THEN
    RAISE EXCEPTION '처리 중 중복 요청이 한도를 사용함'; END IF;
  PERFORM public.finish_ai_generation((reservation->>'lease')::uuid,NULL,NULL);
  other := public.reserve_ai_generation(repeat('a',64),member,coach,false);
  PERFORM public.finish_ai_generation((reservation->>'lease')::uuid,NULL,NULL);
  IF other->>'state'<>'reserved' OR NOT EXISTS (SELECT 1 FROM private.ai_request_guard
      WHERE lease=(other->>'lease')::uuid) THEN RAISE EXCEPTION '실패 후 재시도 잠금 오류'; END IF;
  INSERT INTO private.ai_attempts SELECT clock_timestamp() FROM generate_series(1,3);
  other := public.reserve_ai_generation(repeat('b',64),member,coach,true);
  IF other->>'fallback' IS DISTINCT FROM 'temporary' OR (SELECT count(*) FROM private.ai_attempts)<>5
    THEN RAISE EXCEPTION '분당 5회 초과 차단 오류'; END IF;
  TRUNCATE private.ai_attempts;
  -- 마지막 한 번은 모델 사용, 다음부터 기본 문구. 테스트가 자정 직후라도 일일 한도만 평가한다.
  UPDATE private.ai_budget SET minute_limit=30;
  INSERT INTO private.ai_attempts SELECT clock_timestamp() FROM generate_series(1,19);
  reservation := public.reserve_ai_generation(repeat('c',64),member,coach,true);
  other := public.reserve_ai_generation(repeat('d',64),member,coach,false);
  IF reservation->>'fallback' IS NOT NULL OR other->>'fallback' IS DISTINCT FROM 'daily'
    OR (SELECT count(*) FROM private.ai_attempts)<>20 THEN RAISE EXCEPTION '일일 경계 오류'; END IF;
  UPDATE public.member_profiles SET deleted_at=now(),user_id=NULL WHERE id=member;
  IF EXISTS(SELECT 1 FROM private.ai_request_guard WHERE member_id=member)
    OR (SELECT count(*) FROM private.ai_attempts)<>20
    THEN RAISE EXCEPTION '탈퇴 시 서명 파기 또는 비식별 횟수 유지 오류'; END IF;
END;
$$;
ROLLBACK;
