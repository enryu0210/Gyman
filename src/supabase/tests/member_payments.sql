-- 두 센터의 실적·개인정보를 섞지 않고, 실제 결제일과 환불일이 다른 경우를 검증한다.
BEGIN;
CREATE FUNCTION pg_temp.account(c uuid,m uuid,k uuid) RETURNS jsonb LANGUAGE sql AS $$
  SELECT v FROM jsonb_array_elements(public.member_payment_book(c,m)->'contracts') v WHERE v->>'id'=k::text
$$;
DO $$
DECLARE
  home uuid:=gen_random_uuid();
  away uuid:=gen_random_uuid();
  manager uuid:=gen_random_uuid();
  other uuid:=gen_random_uuid();
  op uuid:=gen_random_uuid();
  coach uuid:=gen_random_uuid();
  replacement uuid:=gen_random_uuid();
  member uuid:=gen_random_uuid();
  outsider uuid:=gen_random_uuid();
  sale uuid:=gen_random_uuid();
  second uuid:=gen_random_uuid();
  external_id uuid:=gen_random_uuid();
  jan date:='2025-01-01';
  feb date:='2025-02-01';
  actor uuid;
  receipt uuid;
  full_id uuid;
  refund_id uuid;
  before jsonb;
  book jsonb;
  version text;
  invalid integer;
BEGIN
  INSERT INTO auth.users(id) VALUES(manager),(other),(op),(coach),(replacement);
  INSERT INTO public.centers(id,name) VALUES(home,'센터'),(away,'다른 센터');
  INSERT INTO public.admin_profiles(user_id,center_id,name,is_service_operator)
    VALUES(manager,home,'관리자',false),(other,away,'외부',false),(op,NULL,'운영자',true);
  INSERT INTO public.trainer_profiles(user_id,center_id,name)
    VALUES(coach,home,'판매자'),(replacement,home,'후임'),(other,away,'외부');
  INSERT INTO public.member_profiles(id,name,center_id,created_by_trainer_id)
    VALUES(member,'본점 회원',home,coach),(outsider,'외부 회원',away,other);
  INSERT INTO public.pt_contracts(id,member_id,trainer_id,total_sessions,start_date,created_at,price)
    VALUES(sale,member,coach,10,jan,jan,1000000),(second,member,coach,2,jan,jan,NULL),
          (external_id,outsider,other,10,jan,jan,900000);
  IF has_function_privilege('anon','public.member_payment_book(uuid,uuid)','execute')
    OR has_table_privilege('authenticated','private.payment_accounts','select,insert,update,delete')
    OR has_table_privilege('authenticated','private.payment_changes','select,insert,update,delete')
    OR has_table_privilege('authenticated','private.payment_entries','select,insert,update,delete')
    OR has_table_privilege('authenticated','private.refundable_receipts','select')
  THEN RAISE EXCEPTION '직접 접근 노출'; END IF;
  SET LOCAL ROLE authenticated;
  FOREACH actor IN ARRAY ARRAY[other,coach,op] LOOP
    PERFORM set_config('request.jwt.claim.sub',actor::text,true);
    BEGIN PERFORM public.member_payment_book(home); RAISE EXCEPTION '권한 외 조회';
    EXCEPTION WHEN insufficient_privilege THEN NULL; END;
    BEGIN PERFORM public.center_collection_report(home,jan); RAISE EXCEPTION '권한 외 집계';
    EXCEPTION WHEN insufficient_privilege THEN NULL; END;
    BEGIN PERFORM public.manage_member_payment(home,sale,'initial:1000000','plan',10); RAISE EXCEPTION '권한 외 저장';
    EXCEPTION WHEN insufficient_privilege THEN NULL; END;
  END LOOP;
  PERFORM set_config('request.jwt.claim.sub',manager::text,true);
  before:=public.center_operating_report(home,jan);
  book:=public.member_payment_book(home);
  IF jsonb_array_length(book->'contracts')<>2 OR book::text LIKE '%외부%'
    OR book#>>'{contracts,0,base}' IS NOT NULL OR book#>>'{contracts,0,entries}' IS NOT NULL
    OR public.member_payment_book(home,outsider)->'contracts'<>'[]'
  THEN RAISE EXCEPTION '미확인 계약 또는 소속 오류'; END IF;
  BEGIN PERFORM public.manage_member_payment(home,external_id,'initial:900000','plan',10); RAISE EXCEPTION '타 센터 계약 저장';
  EXCEPTION WHEN SQLSTATE 'PT409' THEN NULL; END;
  version:=pg_temp.account(home,member,second)->>'revision';
  BEGIN PERFORM public.manage_member_payment(home,second,version,'pay',1,'card',jan); RAISE EXCEPTION '금액 미상 결제';
  EXCEPTION WHEN SQLSTATE 'PT400' THEN NULL; END;
  PERFORM public.manage_member_payment(home,second,version,'plan',1000,p_due=>feb);
  PERFORM public.manage_member_payment(home,second,pg_temp.account(home,member,second)->>'revision','pay',1000,'cash',jan);
  IF pg_temp.account(home,member,second)->>'due' IS NOT NULL THEN RAISE EXCEPTION '완납 예정일 잔류'; END IF;

  version:=pg_temp.account(home,member,sale)->>'revision';
  FOREACH invalid IN ARRAY ARRAY[-1,0,1000001,NULL] LOOP
    BEGIN PERFORM public.manage_member_payment(home,sale,version,'pay',invalid,'card',jan); RAISE EXCEPTION '부적절한 금액';
    EXCEPTION WHEN SQLSTATE 'PT400' THEN NULL; END;
  END LOOP;
  BEGIN PERFORM public.manage_member_payment(home,sale,version,'pay',10,'other',jan); RAISE EXCEPTION '잘못된 수단';
  EXCEPTION WHEN SQLSTATE 'PT400' THEN NULL; END;
  BEGIN PERFORM public.manage_member_payment(home,sale,version,'pay',10,'cash',current_date+2); RAISE EXCEPTION '미래 결제';
  EXCEPTION WHEN SQLSTATE 'PT400' THEN NULL; END;
  PERFORM public.manage_member_payment(home,sale,version,'pay',600000,'card',jan,feb);
  BEGIN PERFORM public.manage_member_payment(home,sale,version,'pay',200000,'card',jan); RAISE EXCEPTION '중복 처리';
  EXCEPTION WHEN SQLSTATE 'PT409' THEN NULL; END;
  book:=pg_temp.account(home,member,sale);
  receipt:=(book#>>'{entries,0,id}')::uuid;
  IF book->>'paid'<>'600000' OR book->>'due'<>feb::text OR receipt IS NULL THEN RAISE EXCEPTION '첫 결제 실패'; END IF;
  PERFORM public.manage_member_payment(home,sale,book->>'revision','pay',100000,'transfer',jan+1,feb);
  version:=pg_temp.account(home,member,sale)->>'revision';
  BEGIN PERFORM public.manage_member_payment(home,sale,version,'plan',699999); RAISE EXCEPTION '청구액 하한';
  EXCEPTION WHEN SQLSTATE 'PT400' THEN NULL; END;
  BEGIN PERFORM public.manage_member_payment(home,sale,version,'refund',1,NULL,jan-1,NULL,receipt); RAISE EXCEPTION '선환불';
  EXCEPTION WHEN SQLSTATE 'PT400' THEN NULL; END;
  BEGIN PERFORM public.manage_member_payment(home,sale,version,'refund',1,NULL,jan,NULL,
       (pg_temp.account(home,member,second)#>>'{entries,0,id}')::uuid); RAISE EXCEPTION '다른 계약 환불';
  EXCEPTION WHEN SQLSTATE 'PT400' THEN NULL; END;
  PERFORM public.manage_member_payment(home,sale,version,'refund',200000,NULL,feb,NULL,receipt);
  book:=pg_temp.account(home,member,sale);
  refund_id:=(book#>>'{entries,0,id}')::uuid;
  version:=book->>'revision';
  IF book->>'refunded'<>'200000' OR book->>'paid'<>'700000' OR book->>'due'<>feb::text
    OR public.center_collection_report(home,jan)->'collections'<>
       '{"card":{"paid":600000,"refunded":0},"cash":{"paid":1000,"refunded":0},"transfer":{"paid":100000,"refunded":0}}'
    OR public.center_collection_report(home,feb)->'collections'<>'{"card":{"paid":0,"refunded":200000}}'
    OR public.center_collection_report(home,jan)-'collections' IS DISTINCT FROM before
  THEN RAISE EXCEPTION '분납·부분 환불 집계 또는 기존 매출 변동'; END IF;
  BEGIN PERFORM public.manage_member_payment(home,sale,version,'refund',400001,NULL,feb,NULL,receipt); RAISE EXCEPTION '초과 환불';
  EXCEPTION WHEN SQLSTATE 'PT400' THEN NULL; END;
  BEGIN PERFORM public.manage_member_payment(home,sale,version,'void',p_entry_id=>receipt); RAISE EXCEPTION '원결제 선취소';
  EXCEPTION WHEN SQLSTATE 'PT409' THEN NULL; END;
  BEGIN PERFORM public.manage_member_payment(home,sale,version,'full',p_date=>jan); RAISE EXCEPTION '마지막 거래 전 종료';
  EXCEPTION WHEN SQLSTATE 'PT400' THEN NULL; END;
  PERFORM public.manage_member_payment(home,sale,version,'full',p_date=>feb+1);
  book:=pg_temp.account(home,member,sale);
  IF book->>'refunded'<>'700000' OR book->>'closed'<>'true' OR book->>'due' IS NOT NULL
    OR public.center_collection_report(home,feb)->'collections'<>
       '{"card":{"paid":0,"refunded":600000},"transfer":{"paid":0,"refunded":100000}}'
  THEN RAISE EXCEPTION '수단별 전체 환불'; END IF;
  full_id:=(book#>>'{entries,0,id}')::uuid;
  BEGIN PERFORM public.manage_member_payment(home,sale,book->>'revision','pay',1,'cash',feb+2); RAISE EXCEPTION '종료 후 청구';
  EXCEPTION WHEN SQLSTATE 'PT400' THEN NULL; END;
  FOREACH receipt IN ARRAY ARRAY[full_id,refund_id,receipt] LOOP
    PERFORM public.manage_member_payment(home,sale,pg_temp.account(home,member,sale)->>'revision','void',p_entry_id=>receipt);
  END LOOP;
  book:=pg_temp.account(home,member,sale);
  IF book->>'paid'<>'100000' OR book->>'refunded'<>'0' OR book->>'closed'<>'false'
    OR jsonb_array_length(book->'entries')<>5 OR public.center_collection_report(home,feb)->'collections'<>'{}'
  THEN RAISE EXCEPTION '취소 후 복원 및 감사 이력'; END IF;
  RESET ROLE;
  IF (SELECT count(*) FROM private.payment_changes WHERE contract_id=sale AND changed_by=manager)<>7
    OR NOT EXISTS (SELECT 1 FROM private.payment_changes WHERE contract_id=second AND action='plan'
                   AND due_on=feb AND base=1000 AND changed_by=manager)
  THEN RAISE EXCEPTION '변경 이력 누락'; END IF;
  UPDATE public.pt_contracts SET trainer_id=replacement,price=1200000 WHERE id=sale;
  book:=pg_temp.account(home,member,sale);
  IF book->>'base'<>'1000000' OR book->>'price'<>'1200000' THEN RAISE EXCEPTION '청구액 덮어쓰기'; END IF;
  UPDATE public.member_profiles SET deleted_at=now() WHERE id=member;
  IF public.member_payment_book(home)::text LIKE '%본점 회원%' OR pg_temp.account(home,member,sale)->>'archived'<>'true'
    OR public.center_collection_report(home,jan)#>>'{collections,transfer,paid}'<>'100000'
  THEN RAISE EXCEPTION '삭제 회원 이름 또는 집계 누락'; END IF;
  BEGIN PERFORM public.manage_member_payment(home,sale,book->>'revision','plan',2000000); RAISE EXCEPTION '보관 계약 변경';
  EXCEPTION WHEN SQLSTATE 'PT409' THEN NULL; END;
END
$$;
ROLLBACK;
