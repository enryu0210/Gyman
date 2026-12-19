-- 격리 환경 전용. 월 경계와 인수인계 이후의 실적을 가상 계정으로 확인한다.
BEGIN;
CREATE FUNCTION pg_temp.trainer_row(report jsonb,trainer uuid) RETURNS jsonb LANGUAGE sql AS $$
  SELECT t FROM jsonb_array_elements(report->'trainers') t WHERE t->>'id'=trainer::text
$$;

DO $$
DECLARE
  home uuid:=gen_random_uuid();
  away uuid:=gen_random_uuid();
  manager uuid:=gen_random_uuid();
  other uuid:=gen_random_uuid();
  op uuid:=gen_random_uuid();
  seller uuid:=gen_random_uuid();
  teacher uuid:=gen_random_uuid();
  member uuid:=gen_random_uuid();
  contract uuid:=gen_random_uuid();
  first_lesson uuid:=gen_random_uuid();
  second_lesson uuid:=gen_random_uuid();
  unknown_lesson uuid:=gen_random_uuid();
  unknown_price uuid:=gen_random_uuid();
  jan date:='2026-01-01';
  feb date:='2026-02-01';
  who uuid;
  report jsonb;
  credit jsonb;
  version text;
  old_revision text;
BEGIN
  INSERT INTO auth.users(id) VALUES(manager),(other),(op),(seller),(teacher);
  INSERT INTO public.centers(id,name) VALUES(home,'본점'),(away,'지점');
  INSERT INTO public.admin_profiles(user_id,center_id,name,is_service_operator)
    VALUES(manager,home,'본점장',false),(other,away,'지점장',false),(op,NULL,'운영자',true);
  INSERT INTO public.trainer_profiles(user_id,center_id,name) VALUES
    (seller,home,'판매'),(teacher,home,'수업'),(other,away,'다른 센터');
  INSERT INTO public.member_profiles(id,center_id,name,created_by_trainer_id) VALUES(member,home,'테스트 회원',seller);
  -- 계약 등록은 한국 기준 1월 1일, 개시일은 2월이다. 수업은 앱에서 입력한 시각을 사용한다.
  INSERT INTO public.pt_contracts(id,member_id,trainer_id,total_sessions,start_date,created_at,price)
    VALUES(contract,member,seller,20,feb,'2025-12-31 15:00+00',1000019);
  INSERT INTO public.sessions(id,contract_id,scheduled_at,status,recorded_by_trainer_id)
    VALUES(first_lesson,contract,'2026-01-31 23:30+00','done',seller),
      (second_lesson,contract,'2026-01-10 09:00+00','scheduled',NULL);
  INSERT INTO public.sessions(contract_id,scheduled_at,status) VALUES
    (contract,'2026-01-11 10:00+00','no_show'),(contract,'2026-01-12 10:00+00','late_cancel'),
    (contract,'2026-01-13 10:00+00','canceled');
  IF has_function_privilege('anon','public.center_settlement(uuid,date)','execute')
    OR has_function_privilege('authenticated','private.settlement_draft(uuid,date)','execute')
    OR has_table_privilege('authenticated','private.settlement_rates','select,insert,update,delete')
    OR has_table_privilege('authenticated','private.settlement_sources','select,insert,update,delete')
    OR has_table_privilege('authenticated','private.settlement_closings','select,insert,update,delete')
  THEN RAISE EXCEPTION '정산 권한 노출'; END IF;
  SET LOCAL ROLE authenticated;
  FOREACH who IN ARRAY ARRAY[op,other,seller,teacher] LOOP
    PERFORM set_config('request.jwt.claim.sub',who::text,true);
    BEGIN
      PERFORM public.center_settlement(home,jan);
      RAISE EXCEPTION '소속 관리자 외 조회';
    EXCEPTION WHEN insufficient_privilege THEN NULL; END;
    BEGIN
      PERFORM public.set_trainer_rates(home,jan,'무효',seller,500,30000);
      RAISE EXCEPTION '소속 관리자 외 수정';
    EXCEPTION WHEN insufficient_privilege THEN NULL; END;
  END LOOP;
  PERFORM set_config('request.jwt.claim.sub',manager::text,true);
  report:=public.center_settlement(home,jan);
  IF report->>'sales'<>'1000019' OR report->>'lessons'<>'1'
    OR report->>'need_rates'<>'1' OR report::text LIKE '%'||other::text||'%'
    OR public.center_settlement(home,'2025-12-01')->>'sales'<>'0'
  THEN RAISE EXCEPTION '월 경계 또는 차감 집계 오류'; END IF;
  BEGIN
    PERFORM public.set_settlement_closed(home,jan,report->>'revision',true);
    RAISE EXCEPTION '미설정 확정 허용';
  EXCEPTION WHEN SQLSTATE 'PT422' THEN NULL; END;
  BEGIN
    PERFORM public.set_trainer_rates(home,jan,report->>'revision',seller,10001,-1);
    RAISE EXCEPTION '잘못된 단가 허용';
  EXCEPTION WHEN SQLSTATE 'PT400' THEN NULL; END;
  PERFORM public.set_trainer_rates(home,jan,report->>'revision',seller,500,25000);
  BEGIN
    PERFORM public.set_trainer_rates(home,jan,report->>'revision',teacher,0,30000);
    RAISE EXCEPTION '이전 화면으로 중복 저장';
  EXCEPTION WHEN SQLSTATE 'PT409' THEN NULL; END;
  PERFORM public.set_trainer_rates(home,jan,public.center_settlement(home,jan)->>'revision',teacher,0,30000);
  SELECT m->>'revision' INTO version FROM jsonb_array_elements(public.admin_handover_overview()->'members') m
    WHERE m->>'id'=member::text;
  PERFORM public.handover_member(member,seller,teacher,version);
  PERFORM set_config('request.jwt.claim.sub',teacher::text,true);
  UPDATE public.sessions SET status='done',recorded_by_trainer_id=teacher WHERE id=second_lesson;
  PERFORM set_config('request.jwt.claim.sub',manager::text,true);
  report:=public.center_settlement(home,jan);
  IF report->>'total' IS DISTINCT FROM '105000'
    OR pg_temp.trainer_row(report,seller)->>'incentive' IS DISTINCT FROM '50000'
    OR pg_temp.trainer_row(report,seller)->>'lessons'<>'1'
    OR pg_temp.trainer_row(report,teacher)->>'teaching'<>'30000'
    OR pg_temp.trainer_row(report,teacher)->>'sales'<>'0'
  THEN RAISE EXCEPTION '인계 후 정산 불일치 %',report; END IF;
  SELECT r INTO credit FROM jsonb_array_elements(public.admin_performance_credits()) r WHERE r->>'trainer_id'=seller::text;
  IF credit->>'revenue' IS DISTINCT FROM '1000019' OR credit->>'done_count'<>'1'
  THEN RAISE EXCEPTION '대시보드 실적 불일치'; END IF;
  BEGIN
    PERFORM public.correct_settlement_item(home,jan,report->>'revision','lesson',first_lesson,other,NULL);
    RAISE EXCEPTION '다른 센터 대강 허용';
  EXCEPTION WHEN SQLSTATE 'PT400' THEN NULL; END;
  PERFORM public.correct_settlement_item(home,jan,report->>'revision','lesson',first_lesson,teacher,NULL);
  report:=public.center_settlement(home,jan);
  IF report->>'total'<>'110000' OR (SELECT recorded_by_trainer_id FROM public.sessions WHERE id=first_lesson)<>seller
  THEN RAISE EXCEPTION '대강 정정 또는 기록자 보존 오류'; END IF;
  old_revision:=report->>'revision';
  PERFORM public.set_settlement_closed(home,jan,old_revision,true);
  BEGIN
    PERFORM public.set_settlement_closed(home,jan,old_revision,true);
    RAISE EXCEPTION '중복 확정 허용';
  EXCEPTION WHEN SQLSTATE 'PT409' THEN NULL; END;
  report:=public.center_settlement(home,jan);
  BEGIN
    PERFORM public.set_trainer_rates(home,jan,report->>'revision',teacher,0,99);
    RAISE EXCEPTION '확정 후 변경 허용';
  EXCEPTION WHEN SQLSTATE 'PT409' THEN NULL; END;
  RESET ROLE;
  PERFORM set_config('request.jwt.claim.sub','',true);
  UPDATE public.sessions SET scheduled_at='2026-02-01 09:00+00' WHERE id=second_lesson;
  INSERT INTO public.sessions(id,contract_id,scheduled_at,status)
    VALUES(unknown_lesson,contract,'2026-02-03 10:00+00','done');
  INSERT INTO public.pt_contracts(id,member_id,trainer_id,total_sessions,start_date,created_at)
    VALUES(unknown_price,member,teacher,10,feb,'2026-02-03 09:00+00');
  SET LOCAL ROLE authenticated;
  PERFORM set_config('request.jwt.claim.sub',manager::text,true);
  report:=public.center_settlement(home,jan);
  IF report->>'changed'<>'true' OR report->>'total'<>'110000' OR report->>'closed_at' IS NULL
  THEN RAISE EXCEPTION '확정본 보존 오류'; END IF;
  version:=report->>'revision';
  report:=public.center_settlement(home,feb);
  IF report->>'lessons'<>'1' OR report->>'missing'<>'2' OR pg_temp.trainer_row(report,teacher)->>'fee'<>'30000'
  THEN RAISE EXCEPTION '이중 집계, 미배정 또는 요율 승계 오류'; END IF;
  PERFORM public.correct_settlement_item(home,feb,report->>'revision','sale',unknown_price,seller,500000);
  PERFORM public.correct_settlement_item(home,feb,public.center_settlement(home,feb)->>'revision','lesson',unknown_lesson,teacher,NULL);
  PERFORM public.set_trainer_rates(home,feb,public.center_settlement(home,feb)->>'revision',teacher,0,40000);
  report:=public.center_settlement(home,feb);
  IF report->>'missing'<>'0' OR report->>'total'<>'65000' OR public.center_settlement(home,jan)->>'total'<>'110000'
  THEN RAISE EXCEPTION '판매자·정산 금액 보완 또는 요율 적용 오류'; END IF;
  PERFORM public.set_settlement_closed(home,jan,version,false);
  IF public.center_settlement(home,jan)->>'total'<>'80000' OR public.center_settlement(home,feb)->>'total'<>'105000'
  THEN RAISE EXCEPTION '확정 취소 후 월별 재계산 오류'; END IF;
  RESET ROLE;
  IF (SELECT count(*) FROM private.settlement_changes WHERE center_id=home)<>3
     OR NOT EXISTS(SELECT 1 FROM private.settlement_closings WHERE center_id=home AND reopened_by=manager)
  THEN RAISE EXCEPTION '처리 이력 오류'; END IF;
END
$$;
ROLLBACK;
