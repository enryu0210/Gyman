-- 연락 대상과 입금 내역을 같은 계약으로 묶고, 이전 달 기준액은 격리된 장부에서만 재현한다.
BEGIN;
CREATE FUNCTION pg_temp.receivable(c uuid,m uuid,k uuid) RETURNS jsonb LANGUAGE sql AS $$
  SELECT v FROM jsonb_array_elements(public.member_recovery_book(c,m)->'contracts') v WHERE v->>'id'=k::text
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
  first_contact uuid;
  last_contact uuid;
  before jsonb;
  book jsonb;
  version text;
  today date:=(now() AT TIME ZONE 'Asia/Seoul')::date;
  period date:=date_trunc('month',today)::date;
  prior date:=(period-interval '1 month')::date;
  invalid text;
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
  IF has_function_privilege('anon','public.member_recovery_book(uuid,uuid)','execute')
    OR has_function_privilege('authenticated','private.monthly_recovery(uuid,date,date)','execute')
    OR has_table_privilege('authenticated','private.receivable_contacts','select,insert,update,delete')
  THEN RAISE EXCEPTION '연락 직접 접근 권한 노출'; END IF;
  SET LOCAL ROLE authenticated;
  FOREACH actor IN ARRAY ARRAY[other,coach,op] LOOP
    PERFORM set_config('request.jwt.claim.sub',actor::text,true);
    BEGIN PERFORM public.member_recovery_book(home,member); RAISE EXCEPTION '권한 외 연락 열람';
    EXCEPTION WHEN insufficient_privilege THEN NULL; END;
    BEGIN PERFORM public.manage_receivable_contact(home,sale,'','record'); RAISE EXCEPTION '권한 외 연락 변경';
    EXCEPTION WHEN insufficient_privilege THEN NULL; END;
    BEGIN PERFORM public.center_recovery_report(home,period); RAISE EXCEPTION '권한 외 회수율 열람';
    EXCEPTION WHEN insufficient_privilege THEN NULL; END;
  END LOOP;
  PERFORM set_config('request.jwt.claim.sub',manager::text,true);
  IF public.center_recovery_report(home,period)->'recovery'<>'{"opening":0,"new":0,"contracts":0,"recovered":0}'
    OR public.member_recovery_book(home,outsider)->'contracts'<>'[]' THEN RAISE EXCEPTION '대상 오류'; END IF;
  FOREACH actor IN ARRAY ARRAY[external_id,sale] LOOP
    BEGIN PERFORM public.manage_receivable_contact(home,actor,'','record',today,'phone','reached');
      RAISE EXCEPTION '타 센터 또는 미확인 계약 변경';
    EXCEPTION WHEN SQLSTATE 'PT409' THEN NULL; END;
  END LOOP;

  PERFORM public.manage_member_payment(home,sale,'initial:1000000','pay',600000,'card',prior,period-1);
  -- 직전 월말과 이번 달 자정의 경계에서 이월/신규가 바뀌는지 확인한다.
  RESET ROLE;
  UPDATE private.payment_changes SET changed_at=(period::timestamp AT TIME ZONE 'Asia/Seoul')-interval '1 second' WHERE contract_id=sale;
  SET LOCAL ROLE authenticated;
  PERFORM public.manage_member_payment(home,second,'initial:?','plan',300000,p_due=>today+3);
  RESET ROLE;
  UPDATE private.payment_changes SET changed_at=period::timestamp AT TIME ZONE 'Asia/Seoul' WHERE contract_id=second;
  SET LOCAL ROLE authenticated;
  before:=public.center_recovery_report(home,period);
  IF before->'recovery'<>'{"opening":400000,"new":300000,"contracts":2,"recovered":0}'
    OR before-'recovery' IS DISTINCT FROM public.center_collection_report(home,period)
    OR public.center_recovery_report(home,prior)#>>'{recovery,new}'<>'400000'
  THEN RAISE EXCEPTION '월 경계 또는 최초 결제 중복 %',before->'recovery'; END IF;
  version:=pg_temp.receivable(home,member,sale)->>'revision';
  FOREACH invalid IN ARRAY ARRAY['unknown',NULL] LOOP
    BEGIN PERFORM public.manage_receivable_contact(home,sale,version,'record',today,invalid,'missed');
      RAISE EXCEPTION '수단 오류'; EXCEPTION WHEN SQLSTATE 'PT400' THEN NULL; END;
  END LOOP;
  BEGIN PERFORM public.manage_receivable_contact(home,sale,version,'record',today+1,'text','reached');
    RAISE EXCEPTION '미래 연락'; EXCEPTION WHEN SQLSTATE 'PT400' THEN NULL; END;
  BEGIN PERFORM public.manage_receivable_contact(home,sale,version,'record',today,'text','reached',repeat('가',501));
    RAISE EXCEPTION '긴 메모'; EXCEPTION WHEN SQLSTATE 'PT400' THEN NULL; END;
  BEGIN PERFORM public.manage_receivable_contact(home,sale,version,'record',today,'text','missed','',today+1);
    RAISE EXCEPTION '부재중 약속 생성'; EXCEPTION WHEN SQLSTATE 'PT400' THEN NULL; END;
  BEGIN PERFORM public.manage_receivable_contact(home,sale,version,'record',today,'text','reached','',today-1);
    RAISE EXCEPTION '과거 약속 생성'; EXCEPTION WHEN SQLSTATE 'PT400' THEN NULL; END;
  BEGIN PERFORM public.manage_receivable_contact(home,sale,version,'record',today,'text','reached','',NULL,today-1);
    RAISE EXCEPTION '과거 후속 연락'; EXCEPTION WHEN SQLSTATE 'PT400' THEN NULL; END;
  PERFORM public.manage_receivable_contact(home,sale,version,'record',today,'phone','reached','상담 내역',today+2,today+3);
  BEGIN PERFORM public.manage_receivable_contact(home,sale,version,'record',today,'phone','reached');
    RAISE EXCEPTION '이전 연락 버전 저장'; EXCEPTION WHEN SQLSTATE 'PT409' THEN NULL; END;
  BEGIN PERFORM public.manage_member_payment(home,sale,version,'pay',10000,'cash',today);
    RAISE EXCEPTION '오래된 장부 저장'; EXCEPTION WHEN SQLSTATE 'PT409' THEN NULL; END;
  book:=pg_temp.receivable(home,member,sale);
  first_contact:=(book#>>'{contacts,0,id}')::uuid;
  IF book#>>'{contacts,0,note}' IS DISTINCT FROM '상담 내역' OR book#>>'{contacts,0,author}' IS DISTINCT FROM '관리자'
     OR book#>>'{contacts,0,promised}' IS DISTINCT FROM (today+2)::text OR book->>'due' IS DISTINCT FROM (period-1)::text
     OR public.member_recovery_book(home)::text LIKE '%상담 내역%' OR public.member_recovery_book(home)::text LIKE '%관리자%'
     OR public.center_recovery_report(home,period) IS DISTINCT FROM before THEN RAISE EXCEPTION '상담·예정일·실적 혼선'; END IF;
  PERFORM public.manage_receivable_contact(home,sale,book->>'revision','record',today,'chat','missed','',today+2,today+1);
  book:=pg_temp.receivable(home,member,sale);
  last_contact:=(book#>>'{contacts,0,id}')::uuid;
  IF jsonb_array_length(book->'contacts')<>2 OR jsonb_array_length(pg_temp.receivable(home,NULL,sale)->'contacts')<>1
    OR book#>>'{contacts,0,result}' IS DISTINCT FROM 'missed' THEN RAISE EXCEPTION '최신 일정 오류'; END IF;
  BEGIN PERFORM public.manage_receivable_contact(home,sale,book->>'revision','void',p_contact_id=>first_contact);
    RAISE EXCEPTION '과거 기록 먼저 취소'; EXCEPTION WHEN SQLSTATE 'PT409' THEN NULL; END;
  PERFORM public.manage_receivable_contact(home,sale,book->>'revision','void',p_contact_id=>last_contact);
  book:=pg_temp.receivable(home,member,sale);
  IF book#>>'{contacts,0,follow_up}' IS DISTINCT FROM (today+3)::text THEN RAISE EXCEPTION '취소 후 복구'; END IF;
  PERFORM public.manage_member_payment(home,sale,book->>'revision','pay',180000,'transfer',today);
  book:=pg_temp.receivable(home,member,sale);
  SELECT (e->>'id')::uuid INTO STRICT receipt FROM jsonb_array_elements(book->'entries') e WHERE e->>'method'='transfer';
  PERFORM public.manage_member_payment(home,sale,book->>'revision','refund',30000,NULL,today,NULL,receipt);
  version:=pg_temp.receivable(home,member,second)->>'revision';
  PERFORM public.manage_member_payment(home,second,version,'plan',200000);
  IF public.center_recovery_report(home,period)->'recovery'<>'{"opening":400000,"new":300000,"contracts":2,"recovered":150000}'
    THEN RAISE EXCEPTION '환불·기준액 정정 처리 오류'; END IF;
  PERFORM public.manage_member_payment(home,second,pg_temp.receivable(home,member,second)->>'revision','pay',200000,'cash',today);
  BEGIN PERFORM public.manage_receivable_contact(home,second,pg_temp.receivable(home,member,second)->>'revision','record',today,'visit','reached');
    RAISE EXCEPTION '완납 후 연락'; EXCEPTION WHEN SQLSTATE 'PT409' THEN NULL; END;
  book:=pg_temp.receivable(home,member,second);
  PERFORM public.manage_member_payment(home,second,book->>'revision','void',p_entry_id=>(book#>>'{entries,0,id}')::uuid);
  IF public.center_recovery_report(home,period)#>>'{recovery,recovered}'<>'150000' THEN RAISE EXCEPTION '취소 실적 중복'; END IF;
  PERFORM public.manage_member_payment(home,sale,pg_temp.receivable(home,member,sale)->>'revision','full',p_date=>today);
  IF public.center_recovery_report(home,period)#>>'{recovery,recovered}'<>'0' THEN RAISE EXCEPTION '전체 환불 후 회수 잔류'; END IF;
  RESET ROLE;
  IF NOT EXISTS(SELECT 1 FROM private.receivable_contacts WHERE id=last_contact AND voided_by=manager)
    THEN RAISE EXCEPTION '취소 이력 누락'; END IF;
  UPDATE public.member_profiles SET deleted_at=now() WHERE id=member;
  IF pg_temp.receivable(home,member,sale)->'contacts'<>'[]' THEN RAISE EXCEPTION '보관 메모 노출'; END IF;
END
$$;
ROLLBACK;
