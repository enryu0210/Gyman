-- 격리 DB 전용. 센터의 확정 기능으로 만든 실제 형식을 사용해야 개인별 필터 검증이 유효하다.
BEGIN;
DO $$
DECLARE
  home uuid:=gen_random_uuid();
  away uuid:=gen_random_uuid();
  manager uuid:=gen_random_uuid();
  other uuid:=gen_random_uuid();
  op uuid:=gen_random_uuid();
  seller uuid:=gen_random_uuid();
  coach uuid:=gen_random_uuid();
  idle uuid:=gen_random_uuid();
  member uuid:=gen_random_uuid();
  contract uuid:=gen_random_uuid();
  jan date:='2026-01-01';
  who uuid;
  report jsonb;
  first_id uuid;
  appeal uuid;
  invalid text;
  idx integer;
BEGIN
  INSERT INTO auth.users(id) VALUES(manager),(other),(op),(seller),(coach),(idle);
  INSERT INTO public.centers(id,name) VALUES(home,'본점'),(away,'지점');
  INSERT INTO public.admin_profiles(user_id,center_id,name,is_service_operator)
    VALUES(manager,home,'센터장',false),(other,away,'다른 센터장',false),(op,NULL,'운영자',true);
  INSERT INTO public.trainer_profiles(user_id,center_id,name) VALUES
    (seller,home,'계약 담당'),(coach,home,'수업 담당'),(idle,home,'실적 없음'),(other,away,'다른 지점 담당');
  INSERT INTO public.member_profiles(id,center_id,name,created_by_trainer_id) VALUES(member,home,'비공개 회원',seller);
  INSERT INTO public.pt_contracts(id,member_id,trainer_id,total_sessions,start_date,created_at,price)
    VALUES(contract,member,seller,20,jan,'2026-01-02 03:00+00',1000000);
  INSERT INTO public.sessions(contract_id,scheduled_at,status,recorded_by_trainer_id)
    VALUES(contract,'2026-01-31 23:30+00','done',coach);
  IF has_function_privilege('anon','public.my_settlement(date)','execute')
    OR has_function_privilege('authenticated','private.personal_statement(jsonb,uuid)','execute')
    OR has_table_privilege('authenticated','private.settlement_appeals','select,insert,update,delete')
    OR has_table_privilege('authenticated','private.settlement_appeal_details','select')
  THEN RAISE EXCEPTION '비공개 권한 확인'; END IF;
  SET LOCAL ROLE authenticated;
  PERFORM set_config('request.jwt.claim.sub',seller::text,true);
  IF public.my_settlement()->'months'<>'[]' OR public.my_settlement(jan)->>'statement' IS NOT NULL
    THEN RAISE EXCEPTION '미확정 자료 노출'; END IF;
  PERFORM set_config('request.jwt.claim.sub',manager::text,true);
  PERFORM public.set_trainer_rates(home,jan,public.center_settlement(home,jan)->>'revision',seller,500,27000);
  PERFORM public.set_trainer_rates(home,jan,public.center_settlement(home,jan)->>'revision',coach,750,30000);
  PERFORM public.set_settlement_closed(home,jan,public.center_settlement(home,jan)->>'revision',true);
  first_id:=(public.center_settlement(home,jan)->>'revision')::uuid;
  FOREACH who IN ARRAY ARRAY[manager,op] LOOP
    PERFORM set_config('request.jwt.claim.sub',who::text,true);
    BEGIN PERFORM public.my_settlement(); RAISE EXCEPTION '비트레이너 조회 허용';
    EXCEPTION WHEN insufficient_privilege THEN NULL; END;
  END LOOP;
  PERFORM set_config('request.jwt.claim.sub',other::text,true);
  IF public.my_settlement()->'months'<>'[]' THEN RAISE EXCEPTION '타 센터 노출'; END IF;
  BEGIN PERFORM public.submit_settlement_appeal(first_id,'타 센터'); RAISE EXCEPTION '타 센터 접수 허용';
  EXCEPTION WHEN SQLSTATE 'PT409' THEN NULL; END;
  PERFORM set_config('request.jwt.claim.sub',coach::text,true);
  report:=public.my_settlement();
  IF report#>>'{statement,teaching}' IS DISTINCT FROM '30000' OR report#>>'{statement,sales}'<>'0'
    OR report#>>'{statement,items,0,kind}'<>'lesson' OR jsonb_array_length(report#>'{statement,items}')<>1
    OR report::text LIKE '%'||seller::text||'%' OR report::text LIKE '%'||member::text||'%'
    OR report::text LIKE '%'||contract::text||'%' OR report::text LIKE '%비공개 회원%'
    OR report#>>'{statement,items,0,price}' IS NOT NULL OR report::text LIKE '%member_id%'
  THEN RAISE EXCEPTION '개인별 항목 분리 실패'; END IF;
  FOREACH invalid IN ARRAY ARRAY[NULL,E' \t\n',repeat('가',1001)] LOOP
    BEGIN PERFORM public.submit_settlement_appeal(first_id,invalid); RAISE EXCEPTION '빈 사유 허용';
    EXCEPTION WHEN SQLSTATE 'PT400' THEN NULL; END;
  END LOOP;
  FOREACH idx IN ARRAY ARRAY[-1,1] LOOP
    BEGIN PERFORM public.submit_settlement_appeal(first_id,'오류',idx); RAISE EXCEPTION '잘못된 순번 허용';
    EXCEPTION WHEN SQLSTATE 'PT400' THEN NULL; END;
  END LOOP;
  PERFORM public.submit_settlement_appeal(first_id,'  수업 단가 확인  ',0);
  BEGIN PERFORM public.submit_settlement_appeal(first_id,'중복'); RAISE EXCEPTION '중복 접수 허용';
  EXCEPTION WHEN SQLSTATE 'PT409' THEN NULL; END;
  report:=public.my_settlement(jan);
  appeal:=(report#>>'{appeals,0,id}')::uuid;
  IF report#>>'{appeals,0,reason}' IS DISTINCT FROM '수업 단가 확인' OR report#>>'{appeals,0,item,kind}'<>'lesson'
    THEN RAISE EXCEPTION '건별 접수 실패'; END IF;
  PERFORM set_config('request.jwt.claim.sub',seller::text,true);
  report:=public.my_settlement();
  IF report#>>'{statement,incentive}' IS DISTINCT FROM '50000' OR report->'appeals'<>'[]'
    OR report#>>'{statement,items,0,price}'<>'1000000'
    THEN RAISE EXCEPTION '타 직원 이의 노출'; END IF;
  FOREACH who IN ARRAY ARRAY[other,coach,op] LOOP
    PERFORM set_config('request.jwt.claim.sub',who::text,true);
    BEGIN PERFORM public.center_settlement_appeals(home); RAISE EXCEPTION '권한 외 목록';
    EXCEPTION WHEN insufficient_privilege THEN NULL; END;
    BEGIN PERFORM public.answer_settlement_appeal(home,appeal,'오류'); RAISE EXCEPTION '권한 외 답변';
    EXCEPTION WHEN insufficient_privilege THEN NULL; END;
  END LOOP;
  PERFORM set_config('request.jwt.claim.sub',other::text,true);
  BEGIN PERFORM public.answer_settlement_appeal(away,appeal,'오류'); RAISE EXCEPTION '타 센터 답변';
  EXCEPTION WHEN SQLSTATE 'PT409' THEN NULL; END;
  PERFORM set_config('request.jwt.claim.sub',manager::text,true);
  IF public.pending_settlement_appeal_count(home)<>1 OR public.center_settlement_appeals(home)#>>'{0,trainer}' IS DISTINCT FROM '수업 담당'
    THEN RAISE EXCEPTION '센터별 접수함 확인'; END IF;
  BEGIN PERFORM public.answer_settlement_appeal(home,appeal,' '); RAISE EXCEPTION '빈 답변 허용';
  EXCEPTION WHEN SQLSTATE 'PT400' THEN NULL; END;
  PERFORM public.answer_settlement_appeal(home,appeal,'단가를 확인했습니다.');
  BEGIN PERFORM public.answer_settlement_appeal(home,appeal,'덮어쓰기'); RAISE EXCEPTION '덮어쓰기 허용';
  EXCEPTION WHEN SQLSTATE 'PT409' THEN NULL; END;
  IF public.pending_settlement_appeal_count(home)<>0 OR public.center_settlement(home,jan)->>'total'<>'80000' THEN RAISE EXCEPTION '답변으로 금액 변경'; END IF;
  PERFORM set_config('request.jwt.claim.sub',coach::text,true);
  IF public.my_settlement()#>>'{appeals,0,answer}' IS DISTINCT FROM '단가를 확인했습니다.'
    THEN RAISE EXCEPTION '본인 답변 조회'; END IF;
  PERFORM public.submit_settlement_appeal(first_id,'추가 확인');
  PERFORM set_config('request.jwt.claim.sub',idle::text,true);
  PERFORM public.submit_settlement_appeal(first_id,'누락');
  PERFORM set_config('request.jwt.claim.sub',manager::text,true);
  PERFORM public.set_settlement_closed(home,jan,first_id::text,false);
  PERFORM set_config('request.jwt.claim.sub',coach::text,true);
  report:=public.my_settlement();
  IF report->>'statement' IS NOT NULL OR report#>>'{appeals,0,withdrawn}' IS DISTINCT FROM 'true'
    OR jsonb_array_length(report->'appeals')<>2 THEN RAISE EXCEPTION '확정 취소 후 이력 확인'; END IF;
  BEGIN PERFORM public.submit_settlement_appeal(first_id,'오래된 화면'); RAISE EXCEPTION '확정 취소 후 접수';
  EXCEPTION WHEN SQLSTATE 'PT409' THEN NULL; END;
  PERFORM set_config('request.jwt.claim.sub',manager::text,true);
  PERFORM public.set_trainer_rates(home,jan,public.center_settlement(home,jan)->>'revision',coach,750,35000);
  PERFORM public.set_settlement_closed(home,jan,public.center_settlement(home,jan)->>'revision',true);
  PERFORM set_config('request.jwt.claim.sub',coach::text,true);
  report:=public.my_settlement();
  IF report#>>'{statement,teaching}' IS DISTINCT FROM '35000' THEN RAISE EXCEPTION '재확정 미반영'; END IF;
  PERFORM public.submit_settlement_appeal((report#>>'{statement,id}')::uuid,'재확정 확인');
  PERFORM set_config('request.jwt.claim.sub',manager::text,true);
  PERFORM public.center_set_trainer_paused(home,coach,true);
  PERFORM set_config('request.jwt.claim.sub',coach::text,true);
  BEGIN PERFORM public.my_settlement(); RAISE EXCEPTION '중지 후 조회 허용';
  EXCEPTION WHEN insufficient_privilege THEN NULL; END;
  BEGIN PERFORM public.submit_settlement_appeal(first_id,'접수'); RAISE EXCEPTION '중지 후 접수 허용';
  EXCEPTION WHEN insufficient_privilege THEN NULL; END;
  RESET ROLE;
  IF (SELECT answered_by FROM private.settlement_appeals WHERE id=appeal) IS DISTINCT FROM manager
    THEN RAISE EXCEPTION '처리자 누락'; END IF;
END
$$;
ROLLBACK;
