-- 원본 정산은 바꾸지 않고 격리된 가상의 두 센터로 비용 관리만 확인한다.
BEGIN;
CREATE FUNCTION pg_temp.book(c uuid,m date) RETURNS jsonb LANGUAGE sql AS $$
  SELECT public.center_operating_report(c,m)->'expenses'
$$;
DO $$
DECLARE
  home uuid:=gen_random_uuid();
  away uuid:=gen_random_uuid();
  manager uuid:=gen_random_uuid();
  other uuid:=gen_random_uuid();
  op uuid:=gen_random_uuid();
  coach uuid:=gen_random_uuid();
  inactive uuid:=gen_random_uuid();
  dec_month date:='2024-12-01';
  jan date:='2025-01-01';
  who uuid;
  item uuid;
  before jsonb;
  book jsonb;
  version text;
  cmd text;
BEGIN
  INSERT INTO auth.users(id) VALUES(manager),(other),(op),(coach),(inactive);
  INSERT INTO public.centers(id,name) VALUES(home,'센터'),(away,'외부');
  INSERT INTO public.admin_profiles(user_id,center_id,name,is_service_operator)
    VALUES(manager,home,'관리자',false),(other,away,'외부 관리자',false),(op,NULL,'운영자',true);
  INSERT INTO public.trainer_profiles(user_id,center_id,name)
    VALUES(coach,home,'트레이너'),(inactive,home,'휴직'),(other,away,'외부 트레이너');
  IF has_function_privilege('anon','public.center_operating_report(uuid,date)','execute')
     OR has_function_privilege('authenticated','private.expense_book(uuid,date)','execute')
     OR has_table_privilege('authenticated','private.operating_expenses','select,insert,update,delete')
     OR has_table_privilege('authenticated','private.operating_months','select,insert,update,delete')
  THEN RAISE EXCEPTION '직접 접근 권한 노출'; END IF;
  SET LOCAL ROLE authenticated;
  FOREACH who IN ARRAY ARRAY[coach,op,other] LOOP
    PERFORM set_config('request.jwt.claim.sub',who::text,true);
    BEGIN PERFORM public.center_operating_report(home,jan); RAISE EXCEPTION '권한 외 열람';
    EXCEPTION WHEN insufficient_privilege THEN NULL; END;
    BEGIN PERFORM public.manage_operating_expenses(home,jan,'','zero'); RAISE EXCEPTION '권한 외 변경';
    EXCEPTION WHEN insufficient_privilege THEN NULL; END;
  END LOOP;
  PERFORM set_config('request.jwt.claim.sub',manager::text,true);
  before:=public.center_monthly_report(home,jan);
  book:=pg_temp.book(home,jan);
  IF book->>'zero' IS DISTINCT FROM 'false' OR book->'entries'<>'[]' OR jsonb_array_length(book->'staff')<>2
    OR book::text LIKE '%'||other::text||'%' THEN RAISE EXCEPTION '기본 상태 오류'; END IF;
  version:=book->>'revision';
  PERFORM public.manage_operating_expenses(home,jan,version,'zero');
  IF pg_temp.book(home,jan)->>'zero'<>'true' THEN RAISE EXCEPTION '0원 확인 실패'; END IF;
  BEGIN PERFORM public.manage_operating_expenses(home,jan,version,'reset'); RAISE EXCEPTION '이전 버전 허용';
  EXCEPTION WHEN SQLSTATE 'PT409' THEN NULL; END;
  PERFORM public.manage_operating_expenses(home,jan,pg_temp.book(home,jan)->>'revision','reset');
  version:=pg_temp.book(home,dec_month)->>'revision';
  BEGIN PERFORM public.manage_operating_expenses(home,dec_month,version,'create',NULL,'salary',NULL,true,10,other);
    RAISE EXCEPTION '타 센터 급여 허용'; EXCEPTION WHEN SQLSTATE 'PT400' THEN NULL; END;
  BEGIN PERFORM public.manage_operating_expenses(home,dec_month,version,'create',NULL,'other','임의',true,-1);
    RAISE EXCEPTION '음수 허용'; EXCEPTION WHEN SQLSTATE 'PT400' THEN NULL; END;
  BEGIN PERFORM public.manage_operating_expenses(home,jan+1,version,'zero');
    RAISE EXCEPTION '월 검증 누락'; EXCEPTION WHEN SQLSTATE 'PT400' THEN NULL; END;
  BEGIN PERFORM public.manage_operating_expenses(home,(date_trunc('month',now())+interval '2 months')::date,version,'zero');
    RAISE EXCEPTION '미래 월 허용'; EXCEPTION WHEN SQLSTATE 'PT400' THEN NULL; END;
  FOREACH who IN ARRAY ARRAY[coach,inactive] LOOP
    PERFORM public.manage_operating_expenses(home,dec_month,pg_temp.book(home,dec_month)->>'revision',
      'create',NULL,'salary','잘못된 이름',true,600000,who);
  END LOOP;
  BEGIN PERFORM public.manage_operating_expenses(home,dec_month,pg_temp.book(home,dec_month)->>'revision',
    'create',NULL,'salary',NULL,true,100,coach); RAISE EXCEPTION '기본급 중복';
  EXCEPTION WHEN SQLSTATE 'PT409' THEN NULL; END;
  PERFORM public.manage_operating_expenses(home,dec_month,pg_temp.book(home,dec_month)->>'revision',
    'create',NULL,'marketing','광고',false,40000);
  PERFORM public.manage_operating_expenses(home,dec_month,pg_temp.book(home,dec_month)->>'revision',
    'create',NULL,'rent','  임대료  ',true,800000);
  PERFORM public.manage_operating_expenses(home,jan,pg_temp.book(home,jan)->>'revision',
    'create',NULL,'rent','임대료',true,900000);
  version:=pg_temp.book(home,jan)->>'revision';
  PERFORM public.center_set_trainer_paused(home,inactive,true);
  BEGIN PERFORM public.manage_operating_expenses(home,jan,version,'copy'); RAISE EXCEPTION '오래된 복사 허용';
  EXCEPTION WHEN SQLSTATE 'PT409' THEN NULL; END;
  book:=pg_temp.book(home,jan);
  IF jsonb_array_length(book->'copyable')<>1 OR book#>>'{copyable,0,title}' IS DISTINCT FROM '트레이너'
  THEN RAISE EXCEPTION '복사 후보 오류 %',book; END IF;
  PERFORM public.manage_operating_expenses(home,jan,book->>'revision','copy');
  book:=pg_temp.book(home,jan);
  IF jsonb_array_length(book->'entries')<>2 OR book->'copyable'<>'[]' THEN RAISE EXCEPTION '선택 복사 실패'; END IF;
  FOREACH cmd IN ARRAY ARRAY['copy','zero'] LOOP
    BEGIN PERFORM public.manage_operating_expenses(home,jan,book->>'revision',cmd); RAISE EXCEPTION '중복 변경 허용';
    EXCEPTION WHEN SQLSTATE 'PT409' THEN NULL; END;
  END LOOP;
  item:=(book#>>'{entries,0,id}')::uuid;
  PERFORM set_config('request.jwt.claim.sub',other::text,true);
  BEGIN PERFORM public.manage_operating_expenses(away,jan,pg_temp.book(away,jan)->>'revision','delete',item);
    RAISE EXCEPTION '타 센터 삭제'; EXCEPTION WHEN SQLSTATE 'PT409' THEN NULL; END;
  PERFORM set_config('request.jwt.claim.sub',manager::text,true);
  BEGIN PERFORM public.manage_operating_expenses(home,jan,book->>'revision','edit',item,'rent',' ',true,1);
    RAISE EXCEPTION '빈 이름 허용'; EXCEPTION WHEN SQLSTATE 'PT400' THEN NULL; END;
  PERFORM public.manage_operating_expenses(home,jan,book->>'revision','edit',item,'rent','임대료',true,910000);
  book:=pg_temp.book(home,jan);
  IF book#>>'{entries,0,amount}' IS DISTINCT FROM '910000' THEN RAISE EXCEPTION '수정 오류'; END IF;
  PERFORM public.manage_operating_expenses(home,jan,book->>'revision','delete',(book#>>'{entries,0,id}')::uuid);
  IF jsonb_array_length(pg_temp.book(home,jan)->'entries')<>1
     OR jsonb_array_length(pg_temp.book(home,dec_month)->'entries')<>4
     OR public.center_monthly_report(home,jan) IS DISTINCT FROM before
  THEN RAISE EXCEPTION '기존 리포트 또는 다른 달에 영향'; END IF;
  RESET ROLE;
  IF (SELECT count(*) FROM private.operating_expenses WHERE voided_by=manager)<>2
    THEN RAISE EXCEPTION '수정·삭제 이력 확인'; END IF;
END
$$;
ROLLBACK;
