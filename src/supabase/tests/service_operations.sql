-- 격리 DB 전용. 실서비스 계정에 권한을 부여하지 않고 세션별 허용 범위를 대조한다.
BEGIN;
DO $$
DECLARE
  a uuid := gen_random_uuid();
  b uuid := gen_random_uuid();
  manager uuid := gen_random_uuid();
  operator_id uuid := gen_random_uuid();
  coach uuid := gen_random_uuid();
  member_id uuid := gen_random_uuid();
  empty_admin uuid := gen_random_uuid();
  new_center uuid;
  incident uuid;
  overview jsonb;
  revision bigint;
  actor uuid;
BEGIN
  INSERT INTO auth.users(id) VALUES (manager),(operator_id),(coach),(member_id),(empty_admin);
  INSERT INTO public.centers(id,name) VALUES (a,'가'),(b,'나');
  INSERT INTO public.trainer_profiles(user_id,center_id,name) VALUES (coach,b,'트레이너');
  INSERT INTO public.member_profiles(user_id,name,created_by_trainer_id,center_id)
    VALUES (member_id,'회원',coach,b);
  INSERT INTO public.admin_profiles(user_id,center_id,name,is_service_operator) VALUES
    (manager,a,'센터장',false),(operator_id,NULL,'운영자',true),(empty_admin,NULL,'미배정',false);
  BEGIN
    UPDATE public.admin_profiles SET center_id=a WHERE user_id=operator_id;
    RAISE EXCEPTION '운영자와 센터 관리자 겸직 허용';
  EXCEPTION WHEN check_violation THEN NULL;
  END;

  IF has_function_privilege('anon','public.operator_overview()','execute')
     OR has_function_privilege('anon','public.operator_add_center(text)','execute')
     OR has_function_privilege('anon','public.operator_record_subscription(uuid,bigint,text,text)','execute')
     OR has_function_privilege('anon','public.operator_report_incident(text)','execute')
     OR has_function_privilege('anon','public.operator_resolve_incident(uuid)','execute')
     OR has_column_privilege('authenticated','public.account_deletion_logs','deleted_user_id','select')
     OR has_column_privilege('authenticated','public.account_deletion_logs','role','select')
     OR has_column_privilege('authenticated','public.centers','deleted_at','update')
     OR has_column_privilege('authenticated','public.centers','name','update')
     OR has_table_privilege('authenticated','private.service_subscription_events','SELECT,INSERT,UPDATE,DELETE')
     OR has_table_privilege('authenticated','private.service_incidents','SELECT,INSERT,UPDATE,DELETE')
  THEN RAISE EXCEPTION '익명 실행 또는 운영 테이블 직접 접근 허용'; END IF;

  SET LOCAL ROLE authenticated;
  FOREACH actor IN ARRAY ARRAY[manager, coach, member_id, empty_admin] LOOP
    PERFORM set_config('request.jwt.claim.sub',actor::text,true);
    BEGIN
      PERFORM public.operator_overview();
      RAISE EXCEPTION '운영 현황 노출';
    EXCEPTION WHEN insufficient_privilege THEN NULL; END;
    BEGIN
      PERFORM public.operator_add_center('새 센터');
      RAISE EXCEPTION '무단 센터 등록';
    EXCEPTION WHEN insufficient_privilege THEN NULL; END;
    BEGIN
      PERFORM public.operator_record_subscription(a,NULL,'active','paid');
      RAISE EXCEPTION '무단 수납 기록';
    EXCEPTION WHEN insufficient_privilege THEN NULL; END;
    BEGIN
      PERFORM public.operator_report_incident('오류');
      RAISE EXCEPTION '무단 장애 등록';
    EXCEPTION WHEN insufficient_privilege THEN NULL; END;
    BEGIN
      PERFORM public.operator_resolve_incident(gen_random_uuid());
      RAISE EXCEPTION '무단 장애 처리';
    EXCEPTION WHEN insufficient_privilege THEN NULL; END;
  END LOOP;
  PERFORM set_config('request.jwt.claim.sub',manager::text,true);
  UPDATE public.centers SET rules='{"late_cancel_hours":24}' WHERE id=a;
  IF NOT FOUND THEN RAISE EXCEPTION '센터 관리자의 정상 규정 저장 차단'; END IF;
  PERFORM set_config('request.jwt.claim.sub',operator_id::text,true);
  IF public.current_admin_center_id() IS NOT NULL OR EXISTS (SELECT 1 FROM public.member_profiles)
     OR EXISTS (SELECT 1 FROM public.trainer_profiles) OR EXISTS (SELECT 1 FROM public.v_admin_contract_overview)
     OR EXISTS (SELECT 1 FROM public.centers)
  THEN RAISE EXCEPTION '운영자에게 센터 내부 자료 노출'; END IF;
  UPDATE public.centers SET rules='{}' WHERE id=a;
  IF FOUND THEN RAISE EXCEPTION '운영자가 센터 규정 변경'; END IF;
  new_center := public.operator_add_center('새 센터');
  BEGIN
    PERFORM public.operator_add_center(' 새 센터 ');
    RAISE EXCEPTION '중복 센터명 허용';
  EXCEPTION WHEN unique_violation THEN NULL; END;
  PERFORM public.operator_record_subscription(new_center,NULL,'trial','unbilled');
  incident := public.operator_report_incident('로그인 지연');
  overview := public.operator_overview();
  IF NOT (overview->'centers' @> jsonb_build_array(jsonb_build_object('id',a),jsonb_build_object('id',b)))
     OR overview->'incidents'->0->>'title' IS DISTINCT FROM '로그인 지연'
     OR (overview->'centers'->0) ? 'rules'
  THEN RAISE EXCEPTION '운영 현황 반환 범위 오류'; END IF;
  SELECT (c->>'revision')::bigint INTO revision
    FROM jsonb_array_elements(overview->'centers') c WHERE c->>'id'=new_center::text;
  IF revision IS NULL THEN RAISE EXCEPTION '구독 기록 누락'; END IF;
  BEGIN
    PERFORM public.operator_record_subscription(new_center,revision,'active','invalid');
    RAISE EXCEPTION '잘못된 수납 상태 허용';
  EXCEPTION WHEN check_violation THEN NULL; END;
  PERFORM public.operator_record_subscription(new_center,revision,'active','paid');
  BEGIN
    PERFORM public.operator_record_subscription(new_center,revision,'ended','overdue');
    RAISE EXCEPTION '오래된 화면에서 덮어쓰기 허용';
  EXCEPTION WHEN serialization_failure THEN NULL; END;
  PERFORM public.operator_resolve_incident(incident);
  BEGIN
    PERFORM public.operator_resolve_incident(incident);
    RAISE EXCEPTION '종료된 장애 중복 처리';
  EXCEPTION WHEN serialization_failure THEN NULL; END;
  overview := public.operator_overview();
  IF overview->'incidents'->0->>'resolved_at' IS NULL OR NOT
     (overview->'centers' @> jsonb_build_array(jsonb_build_object('id',new_center,'payment','paid')))
  THEN RAISE EXCEPTION '장애 종료 또는 수납 상태 반영 실패'; END IF;

  RESET ROLE;
  IF (SELECT count(*) FROM private.service_subscription_events WHERE recorded_by=operator_id) <> 2
     OR NOT EXISTS (SELECT 1 FROM private.service_incidents WHERE id=incident AND resolved_by=operator_id)
  THEN RAISE EXCEPTION '운영자 처리 이력 누락'; END IF;
  INSERT INTO public.trainer_profiles(user_id,center_id,name) VALUES (operator_id,a,'겸직');
  SET LOCAL ROLE authenticated;
  BEGIN
    PERFORM public.operator_overview();
    RAISE EXCEPTION '트레이너 겸직 시 운영 권한 유지';
  EXCEPTION WHEN insufficient_privilege THEN NULL; END;
  RESET ROLE;
  UPDATE public.trainer_profiles SET deleted_at=now() WHERE user_id=operator_id;
  UPDATE public.admin_profiles SET deleted_at=now() WHERE user_id=operator_id;
  SET LOCAL ROLE authenticated;
  BEGIN
    PERFORM public.operator_overview();
    RAISE EXCEPTION '권한 회수 후 운영 현황 노출';
  EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
ROLLBACK;
