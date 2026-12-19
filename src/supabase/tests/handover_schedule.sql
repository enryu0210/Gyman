-- 격리 DB 전용. 휴무·휴게·다른 수업을 조정하며 실제 인계와 활동 중지까지 검증한다.
BEGIN;
DO $$
DECLARE
  studio uuid:=gen_random_uuid();
  other uuid:=gen_random_uuid();
  manager uuid:=gen_random_uuid();
  operator_id uuid:=gen_random_uuid();
  source_id uuid:=gen_random_uuid();
  target_id uuid:=gen_random_uuid();
  client_id uuid:=gen_random_uuid();
  peer uuid:=gen_random_uuid();
  contract uuid:=gen_random_uuid();
  another uuid:=gen_random_uuid();
  lesson uuid:=gen_random_uuid();
  collision uuid:=gen_random_uuid();
  day date:=(now() AT TIME ZONE 'Asia/Seoul')::date+5;
  at_ten timestamptz:=(day+time '10:00') AT TIME ZONE 'UTC';
  version text;
  schedule jsonb;
  viewer uuid;
BEGIN
  INSERT INTO auth.users(id) VALUES(manager),(operator_id),(source_id),(target_id);
  INSERT INTO public.centers(id,name) VALUES(studio,'본점'),(other,'지점');
  INSERT INTO public.admin_profiles(user_id,center_id,name,is_service_operator)
    VALUES(manager,studio,'센터 관리자',false),(operator_id,NULL,'서비스 운영자',true);
  INSERT INTO public.trainer_profiles(user_id,center_id,name)
    VALUES(source_id,studio,'기존'),(target_id,studio,'신규');
  INSERT INTO public.member_profiles(id,center_id,created_by_trainer_id,name)
    VALUES(client_id,studio,source_id,'인계 대상'),(peer,studio,target_id,'다른 회원');
  INSERT INTO public.pt_contracts(id,member_id,trainer_id,total_sessions,start_date)
    VALUES(contract,client_id,source_id,10,current_date),(another,peer,target_id,1,current_date-1);
  INSERT INTO public.sessions(id,contract_id,scheduled_at,status)
    VALUES(lesson,contract,at_ten,'scheduled'),(collision,another,at_ten+interval '40 minutes','scheduled');

  IF has_function_privilege('anon','public.center_handover_schedule(uuid,uuid,uuid,uuid,text)','execute')
  THEN RAISE EXCEPTION '익명 조회 허용'; END IF;
  SET LOCAL ROLE authenticated;
  FOREACH viewer IN ARRAY ARRAY[operator_id,source_id,target_id] LOOP
    PERFORM set_config('request.jwt.claim.sub',viewer::text,true);
    BEGIN
      PERFORM public.center_handover_schedule(studio,client_id,source_id,target_id,'');
      RAISE EXCEPTION '담당 관리자 외 일정 조회';
    EXCEPTION WHEN insufficient_privilege THEN NULL; END;
  END LOOP;
  PERFORM set_config('request.jwt.claim.sub',manager::text,true);
  SELECT m->>'revision' INTO version FROM jsonb_array_elements(public.admin_handover_overview()->'members') m
    WHERE m->>'id'=client_id::text;
  BEGIN
    PERFORM public.center_handover_schedule(other,client_id,source_id,target_id,version);
    RAISE EXCEPTION '잘못된 센터 조회 허용';
  EXCEPTION WHEN insufficient_privilege THEN NULL; END;
  BEGIN
    PERFORM public.center_handover_schedule(studio,client_id,source_id,target_id,'오래된 정보');
    RAISE EXCEPTION '오래된 미리보기 허용';
  EXCEPTION WHEN SQLSTATE 'PT409' THEN NULL; END;
  schedule:=public.center_handover_schedule(studio,client_id,source_id,target_id,version);
  IF schedule->'warnings'->0->>'status' IS DISTINCT FROM 'conflict'
    OR schedule->'warnings'->0->>'time' IS DISTINCT FROM to_char(day,'YYYY-MM-DD')||' 10:00'
    OR schedule::text LIKE '%다른 회원%' THEN RAISE EXCEPTION '겹침·시각 또는 다른 회원 노출 오류'; END IF;
  RESET ROLE;
  UPDATE public.sessions SET scheduled_at=at_ten+interval '50 minutes' WHERE id=collision;
  schedule:=public.center_handover_schedule(studio,client_id,source_id,target_id,version);
  IF schedule->'warnings'->0->>'status' IS DISTINCT FROM 'unknown' THEN RAISE EXCEPTION '근무표 미등록 미표시'; END IF;
  INSERT INTO public.trainer_working_hours(trainer_id,weekday,start_minute,end_minute,break_start,break_end)
    VALUES(target_id,extract(isodow FROM day),540,1080,640,690);
  schedule:=public.center_handover_schedule(studio,client_id,source_id,target_id,version);
  IF schedule->'warnings'->0->>'status' IS DISTINCT FROM 'outside' THEN RAISE EXCEPTION '휴게 시간 누락'; END IF;
  UPDATE public.trainer_working_hours SET break_start=650 WHERE trainer_id=target_id;
  INSERT INTO public.trainer_days_off(trainer_id,day_off) VALUES(target_id,day);
  schedule:=public.center_handover_schedule(studio,client_id,source_id,target_id,version);
  IF schedule->'warnings'->0->>'status' IS DISTINCT FROM 'outside' THEN RAISE EXCEPTION '휴무 누락'; END IF;
  DELETE FROM public.trainer_days_off WHERE trainer_id=target_id;
  UPDATE public.sessions SET status='done' WHERE id=collision;
  SET LOCAL ROLE authenticated;
  PERFORM public.center_set_trainer_paused(studio,target_id,true);
  IF (public.admin_handover_overview()->'trainers')::text LIKE '%'||target_id::text||'%'
    THEN RAISE EXCEPTION '중지된 인계 후보 표시'; END IF;
  BEGIN
    PERFORM public.center_handover_schedule(studio,client_id,source_id,target_id,version);
    RAISE EXCEPTION '중지된 대상 일정 조회';
  EXCEPTION WHEN SQLSTATE 'PT403' THEN NULL; END;
  BEGIN
    PERFORM public.handover_member(client_id,source_id,target_id,version);
    RAISE EXCEPTION '중지된 대상 인계';
  EXCEPTION WHEN SQLSTATE 'PT403' THEN NULL; END;
  PERFORM public.center_set_trainer_paused(studio,target_id,false);
  schedule:=public.center_handover_schedule(studio,client_id,source_id,target_id,version);
  IF schedule IS DISTINCT FROM '{"total":1,"warnings":[]}'::jsonb THEN RAISE EXCEPTION '정상 수업 경고'; END IF;
  PERFORM public.handover_member(client_id,source_id,target_id,version);
  PERFORM public.center_set_trainer_paused(studio,source_id,true);
  BEGIN
    PERFORM public.center_set_trainer_paused(studio,target_id,true);
    RAISE EXCEPTION '인계받은 계약 보호 누락';
  EXCEPTION WHEN SQLSTATE 'P1002' THEN NULL; END;
  RESET ROLE;
  IF NOT EXISTS(SELECT 1 FROM private.booking_slots WHERE session_id=lesson AND trainer_id=target_id AND start_minute=at_ten)
     OR (SELECT count(*) FROM private.member_handovers WHERE member_id=client_id)<>1
  THEN RAISE EXCEPTION '예약 시간이나 변경 이력 오류'; END IF;
END
$$;
ROLLBACK;
