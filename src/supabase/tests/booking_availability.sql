-- 0045 적용 후 격리된 로컬 DB에서만 실행한다. 회원과 트레이너의 실제 RLS로 확인한다.
BEGIN;
CREATE FUNCTION pg_temp.expect_closed(contract uuid, start_at timestamptz)
RETURNS void LANGUAGE plpgsql AS $$
BEGIN
  INSERT INTO public.sessions(contract_id, scheduled_at, status)
  VALUES (contract, start_at, 'requested');
  RAISE EXCEPTION '신청할 수 없는 시간이 저장되었습니다. %', start_at;
EXCEPTION WHEN SQLSTATE 'PT422' THEN NULL;
END;
$$;

DO $$
DECLARE
  coach uuid := gen_random_uuid();
  other_coach uuid := gen_random_uuid();
  member_user uuid := gen_random_uuid();
  member uuid := gen_random_uuid();
  other_member uuid := gen_random_uuid();
  own uuid := gen_random_uuid();
  another uuid := gen_random_uuid();
  foreign_contract uuid := gen_random_uuid();
  day_to_book date := (statement_timestamp() AT TIME ZONE 'Asia/Seoul')::date + 3;
  at_three timestamptz := (day_to_book + time '15:00') AT TIME ZONE 'UTC';
  result jsonb;
BEGIN
  INSERT INTO auth.users(id) VALUES (coach), (other_coach), (member_user);
  INSERT INTO public.trainer_profiles(user_id,name) VALUES (coach,'가'), (other_coach,'나');
  INSERT INTO public.member_profiles(id,user_id,name,created_by_trainer_id)
  VALUES (member, member_user, '회원', coach), (other_member, NULL, '다른 회원', coach);
  INSERT INTO public.pt_contracts(id,trainer_id,member_id,total_sessions,start_date)
  VALUES (own,coach,member,10,current_date), (another,other_coach,member,10,current_date),
         (foreign_contract,coach,other_member,10,current_date);

  IF has_function_privilege('anon','public.member_booking_availability(uuid,date)','EXECUTE')
    OR has_function_privilege('authenticated','private.booking_start_minutes(uuid,date)','EXECUTE')
  THEN RAISE EXCEPTION '조회 권한이 너무 넓습니다.'; END IF;

  SET LOCAL ROLE authenticated;
  PERFORM set_config('request.jwt.claim.sub', member_user::text, true);
  result := public.member_booking_availability(own, day_to_book);
  IF result IS DISTINCT FROM '{"configured":false,"minutes":[]}'::jsonb THEN
    RAISE EXCEPTION '미등록 상태 오류 %', result;
  END IF;
  PERFORM pg_temp.expect_closed(own, at_three);
  BEGIN
    PERFORM public.member_booking_availability(foreign_contract, day_to_book);
    RAISE EXCEPTION '다른 회원의 계약으로 조회되었습니다.';
  EXCEPTION WHEN SQLSTATE 'PT403' THEN NULL;
  END;
  BEGIN
    INSERT INTO public.trainer_working_hours VALUES (coach,1,540,1080);
    RAISE EXCEPTION '회원이 근무 시간을 변경했습니다.';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;

  PERFORM set_config('request.jwt.claim.sub', coach::text, true);
  -- 휴무와 미등록을 구별한다. 15~17시 근무의 마지막 시작 시각은 16시 10분이다.
  INSERT INTO public.trainer_working_hours
  SELECT coach, d, NULL::smallint, NULL::smallint FROM generate_series(1,7) d;
  UPDATE public.trainer_working_hours SET start_minute=900, end_minute=1020
  WHERE trainer_id=coach AND weekday=extract(isodow FROM day_to_book);
  BEGIN
    UPDATE public.trainer_working_hours SET end_minute=940 WHERE start_minute=900;
    RAISE EXCEPTION '50분 미만의 근무 시간이 저장되었습니다.';
  EXCEPTION WHEN check_violation THEN NULL;
  END;
  PERFORM set_config('request.jwt.claim.sub', other_coach::text, true);
  IF EXISTS (SELECT 1 FROM public.trainer_working_hours) THEN
    RAISE EXCEPTION '다른 트레이너의 근무 시간이 보입니다.';
  END IF;
  PERFORM set_config('request.jwt.claim.sub', member_user::text, true);
  IF public.member_booking_availability(own,day_to_book+1)
      IS DISTINCT FROM '{"configured":true,"minutes":[]}'::jsonb THEN
    RAISE EXCEPTION '휴무일 표시 오류';
  END IF;
  IF public.member_booking_availability(own,day_to_book)
      IS DISTINCT FROM '{"configured":true,"minutes":[900,910,920,930,940,950,960,970]}'::jsonb THEN
    RAISE EXCEPTION '근무 시작과 종료 경계 오류';
  END IF;
  PERFORM pg_temp.expect_closed(own, at_three + interval '5 minutes');
  PERFORM pg_temp.expect_closed(own, at_three + interval '1 second');
  PERFORM pg_temp.expect_closed(own, at_three + interval '80 minutes');
  PERFORM pg_temp.expect_closed(own, at_three + interval '24 hours');
  PERFORM pg_temp.expect_closed(own, at_three - interval '7 days');
  PERFORM pg_temp.expect_closed(own, at_three + interval '371 days');

  -- 트레이너의 다른 회원 신청과 본인의 다른 트레이너 수업을 모두 제외한다.
  PERFORM set_config('request.jwt.claim.sub', coach::text, true);
  INSERT INTO public.sessions(contract_id,scheduled_at,status)
  VALUES (foreign_contract,at_three,'requested');
  PERFORM set_config('request.jwt.claim.sub', member_user::text, true);
  IF EXISTS (SELECT 1 FROM public.trainer_working_hours)
     OR EXISTS (SELECT 1 FROM public.sessions WHERE contract_id=foreign_contract)
     OR public.member_booking_availability(own,day_to_book)
       IS DISTINCT FROM '{"configured":true,"minutes":[950,960,970]}'::jsonb
  THEN RAISE EXCEPTION '첫 신청 선점 또는 회원 정보 분리 오류'; END IF;
  PERFORM set_config('request.jwt.claim.sub', other_coach::text, true);
  INSERT INTO public.sessions(contract_id,scheduled_at,status)
  VALUES (another,at_three + interval '50 minutes','scheduled');
  PERFORM set_config('request.jwt.claim.sub', member_user::text, true);
  IF public.member_booking_availability(own,day_to_book)->'minutes' <> '[]'::jsonb
  THEN RAISE EXCEPTION '본인 일정 겹침 오류'; END IF;
  PERFORM set_config('request.jwt.claim.sub', other_coach::text, true);
  UPDATE public.sessions SET status='canceled' WHERE contract_id=another;
  PERFORM set_config('request.jwt.claim.sub', member_user::text, true);
  INSERT INTO public.sessions(contract_id,scheduled_at,status)
  VALUES (own,at_three + interval '50 minutes','requested');
  DELETE FROM public.sessions WHERE contract_id=own;
  IF public.member_booking_availability(own,day_to_book)->'minutes' <> '[950,960,970]'::jsonb
  THEN RAISE EXCEPTION '철회 후 시간 복원 오류'; END IF;

  -- 조회와 신청 사이에 근무 시간이 바뀌어도 이전 선택을 저장하지 않는다.
  PERFORM set_config('request.jwt.claim.sub', coach::text, true);
  UPDATE public.trainer_working_hours SET start_minute=NULL,end_minute=NULL;
  UPDATE public.sessions SET status='scheduled' WHERE contract_id=foreign_contract;
  PERFORM set_config('request.jwt.claim.sub', member_user::text, true);
  PERFORM pg_temp.expect_closed(own, at_three + interval '50 minutes');
END;
$$;
ROLLBACK;
