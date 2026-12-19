-- 격리 DB에서만 실행한다. 달력 날짜와 시간 계산이 DB 세션 시간대에 흔들리지 않아야 한다.
BEGIN;
SET LOCAL TIME ZONE 'America/New_York';
DO $$
DECLARE
  coach uuid := gen_random_uuid();
  other_coach uuid := gen_random_uuid();
  customer uuid := gen_random_uuid();
  member uuid := gen_random_uuid();
  contract uuid := gen_random_uuid();
  target date := (statement_timestamp() AT TIME ZONE 'Asia/Seoul')::date + 3;
  at_noon timestamptz := (target + time '12:00') AT TIME ZONE 'UTC';
  slots jsonb;
BEGIN
  INSERT INTO auth.users(id) VALUES (coach), (other_coach), (customer);
  INSERT INTO public.trainer_profiles(user_id,name) VALUES (coach,'담당'), (other_coach,'다른 담당');
  INSERT INTO public.member_profiles(id,user_id,name,created_by_trainer_id)
    VALUES (member,customer,'테스트',coach);
  INSERT INTO public.pt_contracts(id,trainer_id,member_id,total_sessions,start_date)
    VALUES (contract,coach,member,10,current_date);

  SET LOCAL ROLE authenticated;
  PERFORM set_config('request.jwt.claim.sub',coach::text,true);
  INSERT INTO public.trainer_working_hours
    (trainer_id,weekday,start_minute,end_minute,break_start,break_end)
    VALUES (coach,extract(isodow FROM target),660,840,720,780);
  BEGIN
    UPDATE public.trainer_working_hours SET break_start=NULL;
    RAISE EXCEPTION '휴게 시작 누락 허용';
  EXCEPTION WHEN check_violation THEN NULL;
  END;
  BEGIN
    UPDATE public.trainer_working_hours SET break_start=685;
    RAISE EXCEPTION '잘못된 단위 허용';
  EXCEPTION WHEN check_violation THEN NULL;
  END;
  BEGIN
    UPDATE public.trainer_working_hours SET break_end=850;
    RAISE EXCEPTION '근무 밖 휴게 시간 허용';
  EXCEPTION WHEN check_violation THEN NULL;
  END;
  BEGIN
    UPDATE public.trainer_working_hours SET break_start=700,break_end=800;
    RAISE EXCEPTION '50분 수업 불가능한 근무 허용';
  EXCEPTION WHEN check_violation THEN NULL;
  END;
  BEGIN
    INSERT INTO public.trainer_days_off VALUES (coach,target+363);
    RAISE EXCEPTION '등록 가능 기간 초과';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;

  PERFORM set_config('request.jwt.claim.sub',customer::text,true);
  slots := public.member_booking_availability(contract,target);
  IF slots IS DISTINCT FROM '{"configured":true,"minutes":[660,670,780,790]}'::jsonb THEN
    RAISE EXCEPTION '휴게 구간 경계 오류 %', slots;
  END IF;
  BEGIN
    INSERT INTO public.sessions(contract_id,scheduled_at,status)
      VALUES (contract,at_noon - interval '40 minutes','requested');
    RAISE EXCEPTION '점심시간과 10분 겹치는 신청 허용';
  EXCEPTION WHEN SQLSTATE 'PT422' THEN NULL;
  END;
  INSERT INTO public.sessions(contract_id,scheduled_at,status)
    VALUES (contract,at_noon - interval '50 minutes','requested');

  PERFORM set_config('request.jwt.claim.sub',coach::text,true);
  INSERT INTO public.trainer_days_off VALUES (coach,target);
  PERFORM set_config('request.jwt.claim.sub',other_coach::text,true);
  IF EXISTS(SELECT 1 FROM public.trainer_days_off) THEN RAISE EXCEPTION '다른 트레이너 휴무 노출'; END IF;
  DELETE FROM public.trainer_days_off WHERE trainer_id=coach;
  IF FOUND THEN RAISE EXCEPTION '다른 트레이너 휴무 해제'; END IF;
  BEGIN
    INSERT INTO public.trainer_days_off VALUES (coach,target+1);
    RAISE EXCEPTION '다른 트레이너 휴무 등록';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;

  PERFORM set_config('request.jwt.claim.sub',customer::text,true);
  IF EXISTS(SELECT 1 FROM public.trainer_days_off)
    OR public.member_booking_availability(contract,target)
       IS DISTINCT FROM '{"configured":true,"minutes":[]}'::jsonb
    OR public.member_booking_availability(contract,target+7) IS DISTINCT FROM slots
    OR NOT EXISTS(SELECT 1 FROM public.sessions WHERE contract_id=contract AND status='requested')
  THEN RAISE EXCEPTION '휴무 노출·다음 주 또는 기존 수업 영향'; END IF;
  BEGIN
    INSERT INTO public.sessions(contract_id,scheduled_at,status)
      VALUES (contract,at_noon + interval '1 hour','requested');
    RAISE EXCEPTION '휴무일 직접 신청 허용';
  EXCEPTION WHEN SQLSTATE 'PT422' THEN NULL;
  END;
  PERFORM set_config('request.jwt.claim.sub',coach::text,true);
  DELETE FROM public.trainer_days_off WHERE trainer_id=coach AND day_off=target;
  PERFORM set_config('request.jwt.claim.sub',customer::text,true);
  IF public.member_booking_availability(contract,target)->'minutes' <> '[780,790]'::jsonb
  THEN RAISE EXCEPTION '해제 후 잔여 시간 복원 오류'; END IF;
END;
$$;
ROLLBACK;
