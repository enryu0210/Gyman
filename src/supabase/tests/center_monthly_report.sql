-- 격리 DB에서 연말 경계, 인계된 실적, 중복 계약과 과거 소진일을 검증한다.
BEGIN;
DO $$
DECLARE
  home uuid:=gen_random_uuid();
  away uuid:=gen_random_uuid();
  manager uuid:=gen_random_uuid();
  other uuid:=gen_random_uuid();
  op uuid:=gen_random_uuid();
  seller uuid:=gen_random_uuid();
  teacher uuid:=gen_random_uuid();
  a uuid:=gen_random_uuid();
  b uuid:=gen_random_uuid();
  c uuid:=gen_random_uuid();
  d uuid:=gen_random_uuid();
  outsider uuid:=gen_random_uuid();
  spent uuid:=gen_random_uuid();
  later uuid:=gen_random_uuid();
  followup uuid:=gen_random_uuid();
  jan date:='2025-01-01';
  who uuid;
  report jsonb;
  draft jsonb;
  bad date;
BEGIN
  INSERT INTO auth.users(id) VALUES(manager),(other),(op),(seller),(teacher);
  INSERT INTO public.centers(id,name) VALUES(home,'본점'),(away,'다른 지점');
  INSERT INTO public.admin_profiles(user_id,center_id,name,is_service_operator)
    VALUES(manager,home,'센터장',false),(other,away,'지점장',false),(op,NULL,'운영자',true);
  INSERT INTO public.trainer_profiles(user_id,center_id,name)
    VALUES(seller,home,'판매'),(teacher,home,'진행'),(other,away,'다른 지점 트레이너');
  INSERT INTO public.member_profiles(id,name,center_id,created_by_trainer_id)
    VALUES(a,'만료와 갱신',home,seller),(b,'횟수 소진',home,seller),(c,'다음 달 종료',home,seller),
      (d,'신규 중복',home,seller),(outsider,'외부 회원',away,other);
  INSERT INTO public.pt_contracts(id,member_id,trainer_id,total_sessions,start_date,end_date,created_at,price) VALUES
    (gen_random_uuid(),a,seller,5,'2024-12-01','2025-01-31','2024-12-01 02:00+00',300000),
    (spent,b,seller,2,'2024-12-10',NULL,'2024-12-10 00:00+00',200000),
    (later,c,seller,2,'2024-12-31',NULL,'2024-12-31 14:59+00',300000),
    (followup,a,seller,10,'2025-02-01',NULL,'2024-12-31 15:00+00',500000),
    (gen_random_uuid(),d,seller,5,jan,NULL,'2025-01-07 02:00+00',300000),
    (gen_random_uuid(),d,teacher,3,jan,NULL,'2025-01-09 02:00+00',200000),
    (gen_random_uuid(),outsider,other,3,jan,NULL,'2025-01-09 03:00+00',999999);
  INSERT INTO public.sessions(contract_id,scheduled_at,status,recorded_by_trainer_id) VALUES
    (spent,'2025-01-02 12:00+00','no_show',NULL),(spent,'2025-01-31 23:50+00','late_cancel',NULL),
    (later,'2025-01-04 10:00+00','done',teacher),(later,'2025-01-19 12:00+00','canceled',NULL),
    (later,'2025-02-01 00:01+00','done',teacher);
  IF has_function_privilege('anon','public.center_monthly_report(uuid,date)','execute')
    OR has_function_privilege('authenticated','private.monthly_member_counts(uuid,date,date)','execute')
    OR has_function_privilege('authenticated','private.monthly_sales_trend(uuid,date)','execute')
  THEN RAISE EXCEPTION '공개 권한 확인'; END IF;
  SET LOCAL ROLE authenticated;
  FOREACH who IN ARRAY ARRAY[other,op,seller,teacher] LOOP
    PERFORM set_config('request.jwt.claim.sub',who::text,true);
    BEGIN PERFORM public.center_monthly_report(home,jan); RAISE EXCEPTION '권한 외 조회';
    EXCEPTION WHEN insufficient_privilege THEN NULL; END;
  END LOOP;
  PERFORM set_config('request.jwt.claim.sub',manager::text,true);
  FOREACH bad IN ARRAY ARRAY[NULL,jan+1,(date_trunc('month',now())+interval '2 months')::date] LOOP
    BEGIN PERFORM public.center_monthly_report(home,bad); RAISE EXCEPTION '월 유효성 확인';
    EXCEPTION WHEN SQLSTATE 'PT400' THEN NULL; END;
  END LOOP;
  report:=public.center_monthly_report(home,jan);
  IF report->'members' IS DISTINCT FROM
    '{"registered":2,"new":1,"ending":2,"renewed":1,"opening":3,"lost":1,"remaining":3}'::jsonb
    OR report#>>'{trend,4,sales}' IS DISTINCT FROM '800000' OR report#>>'{trend,5,sales}' IS DISTINCT FROM '1000000'
    OR report#>>'{trend,0,month}'<>'2024-08-01' OR report->>'need_rates'<>'2'
    OR report#>>'{trainers,0,incentive}' IS NOT NULL OR jsonb_array_length(report->'trainers')<>2
    OR report::text LIKE '%다른 지점%' OR report::text LIKE '%신규 중복%' OR report::text LIKE '%'||a::text||'%'
  THEN RAISE EXCEPTION '회원·매출·공개 범위 불일치 %',report; END IF;
  IF public.center_monthly_report(home,'2025-02-01')#>>'{members,lost}' IS DISTINCT FROM '1'
    OR public.center_monthly_report(home,'2024-07-01')#>>'{members,registered}'<>'0'
  THEN RAISE EXCEPTION '시점별 소진 판정 오류'; END IF;
  PERFORM public.set_trainer_rates(home,jan,public.center_settlement(home,jan)->>'revision',seller,500,25000);
  PERFORM public.set_trainer_rates(home,jan,public.center_settlement(home,jan)->>'revision',teacher,0,30000);
  report:=public.center_monthly_report(home,jan);
  IF report#>>'{trainers,0,incentive}' IS DISTINCT FROM '40000'
    OR report#>>'{trainers,1,teaching}' IS DISTINCT FROM '30000' OR report#>>'{trainers,1,lessons}'<>'1'
    OR report#>>'{trend,5,closed}'<>'false' OR report->>'need_rates'<>'0'
    THEN RAISE EXCEPTION '예상 정산 불일치 %',report; END IF;
  draft:=public.center_settlement(home,jan);
  PERFORM public.correct_settlement_item(home,jan,draft->>'revision','sale',followup,seller,600000);
  PERFORM public.set_settlement_closed(home,jan,public.center_settlement(home,jan)->>'revision',true);
  RESET ROLE;
  PERFORM set_config('request.jwt.claim.sub','',true);
  INSERT INTO public.pt_contracts(member_id,trainer_id,total_sessions,start_date,created_at)
    VALUES(d,seller,2,jan,'2025-01-23 12:00+00');
  INSERT INTO public.sessions(contract_id,scheduled_at,status)
    VALUES(followup,'2025-01-28 13:00+00','done');
  SET LOCAL ROLE authenticated;
  PERFORM set_config('request.jwt.claim.sub',manager::text,true);
  report:=public.center_monthly_report(home,jan);
  IF report->>'changed' IS DISTINCT FROM 'true' OR report#>>'{trend,5,closed}'<>'true'
    OR report#>>'{trend,5,sales}'<>'1100000' OR report#>>'{trend,5,unknown}'<>'0'
    OR report#>>'{trainers,0,incentive}'<>'45000' OR report->>'missing'<>'0'
    OR public.center_monthly_report(home,'2025-02-01')#>>'{trend,4,sales}'<>'1100000'
  THEN RAISE EXCEPTION '확정본 보존 오류 %',report; END IF;
  PERFORM public.set_settlement_closed(home,jan,public.center_settlement(home,jan)->>'revision',false);
  report:=public.center_monthly_report(home,jan);
  IF report->>'missing' IS DISTINCT FROM '2' OR report#>>'{trend,5,unknown}'<>'1'
    OR report#>>'{trainers,0,incentive}' IS NOT NULL OR report#>>'{trainers,2,assigned}'<>'false'
  THEN RAISE EXCEPTION '금액 미입력·미배정 처리 오류 %',report; END IF;
  RESET ROLE;
END
$$;
ROLLBACK;
