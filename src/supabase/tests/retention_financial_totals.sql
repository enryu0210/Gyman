-- 탈퇴 및 보관 기간 경과 시 수업 본문과 과금 근거를 분리하는 절차를 가상 자료로 확인한다.
BEGIN;
DO $$
DECLARE
  home uuid := gen_random_uuid();
  manager uuid := gen_random_uuid();
  trainer uuid := gen_random_uuid();
  customer uuid := gen_random_uuid();
  member uuid := gen_random_uuid();
  contract uuid := gen_random_uuid();
  lesson uuid := gen_random_uuid();
  month_start date := date_trunc('month', current_date - interval '4 years')::date;
  before_report jsonb;
  after_report jsonb;
BEGIN
  INSERT INTO auth.users(id) VALUES(manager),(trainer),(customer);
  INSERT INTO public.centers(id,name) VALUES(home,'가상 센터');
  INSERT INTO public.admin_profiles(user_id,center_id,name) VALUES(manager,home,'관리자');
  INSERT INTO public.trainer_profiles(user_id,center_id,name) VALUES(trainer,home,'담당');
  INSERT INTO public.member_profiles(id,user_id,center_id,name,created_by_trainer_id)
    VALUES(member,customer,home,'가상 회원',trainer);
  INSERT INTO public.pt_contracts(id,member_id,trainer_id,total_sessions,start_date,end_date,created_at,price)
    VALUES(contract,member,trainer,10,month_start,month_start+30,month_start+interval '2 days',500000);
  INSERT INTO public.sessions(id,contract_id,scheduled_at,status,recorded_by_trainer_id)
    VALUES(lesson,contract,month_start+interval '3 days','done',trainer);
  INSERT INTO public.session_records(session_id,exercises,next_memo) VALUES(lesson,'[]','연습 기록');
  INSERT INTO public.member_notes(member_id,trainer_id,content) VALUES(member,trainer,'연습 메모');

  PERFORM set_config('request.jwt.claim.sub',manager::text,true);
  SET LOCAL ROLE authenticated;
  PERFORM public.set_trainer_rates(home,month_start,public.center_settlement(home,month_start)->>'revision',trainer,500,25000);
  before_report := public.center_settlement(home,month_start);
  RESET ROLE;
  PERFORM set_config('request.jwt.claim.sub','',true);
  PERFORM public.prepare_member_deletion(customer,NULL,NULL);
  -- 계약은 5년까지 남으므로 차감의 근거인 sessions 행은 그대로 둔다.
  DELETE FROM public.session_records WHERE session_id=lesson;
  DELETE FROM public.member_notes WHERE member_id=member;
  IF (SELECT remaining_sessions FROM public.v_contract_status WHERE contract_id=contract) IS DISTINCT FROM 9
    THEN RAISE EXCEPTION '보관 자료 정리 후 잔여 횟수 불일치'; END IF;

  PERFORM set_config('request.jwt.claim.sub',manager::text,true);
  SET LOCAL ROLE authenticated;
  after_report := public.center_settlement(home,month_start);
  IF before_report->>'total' IS DISTINCT FROM '50000'
    OR before_report->>'total' IS DISTINCT FROM after_report->>'total'
    OR before_report->>'lessons' IS DISTINCT FROM after_report->>'lessons'
    THEN RAISE EXCEPTION '자료 정리 후 판매 인센티브 또는 수업료 불일치'; END IF;
END $$;
ROLLBACK;
