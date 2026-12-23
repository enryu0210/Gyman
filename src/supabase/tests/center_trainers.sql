-- 격리된 테스트 DB 전용. 이름·이메일과 수업은 임시로 만들고 모두 되돌린다.
BEGIN;
DO $$
DECLARE
  a uuid:=gen_random_uuid();
  b uuid:=gen_random_uuid();
  manager uuid:=gen_random_uuid();
  other_manager uuid:=gen_random_uuid();
  operator_id uuid:=gen_random_uuid();
  coach uuid:=gen_random_uuid();
  other_coach uuid:=gen_random_uuid();
  former uuid:=gen_random_uuid();
  member_user uuid:=gen_random_uuid();
  member_key uuid:=gen_random_uuid();
  contract uuid:=gen_random_uuid();
  who uuid;
  invite jsonb;
  second jsonb;
  code text;
  record_data jsonb;
  address text:='coach+1@example.test';
BEGIN
  INSERT INTO auth.users(id,email,email_confirmed_at) VALUES
    (manager,'a@example.test',now()),(other_manager,'b@example.test',now()),
    (operator_id,'op@example.test',now()),(other_coach,'other@example.test',now()),
    (former,'former@example.test',now()),(member_user,'member@example.test',now());
  INSERT INTO public.centers(id,name) VALUES(a,'가 센터'),(b,'나 센터');
  INSERT INTO public.admin_profiles(user_id,center_id,name,is_service_operator)
    VALUES(manager,a,'가 관리자',false),(other_manager,b,'나 관리자',false),(operator_id,NULL,'운영자',true);
  INSERT INTO public.trainer_profiles(user_id,center_id,name,deleted_at)
    VALUES(other_coach,b,'다른 센터',NULL),(former,a,'이전 탈퇴',now());
  INSERT INTO public.member_profiles(id,user_id,center_id,name,created_by_trainer_id)
    VALUES(member_key,member_user,b,'회원',other_coach);
  IF has_table_privilege('authenticated','private.center_trainer_invites','SELECT,INSERT,UPDATE,DELETE')
    OR has_table_privilege('authenticated','private.center_trainer_pauses','SELECT,INSERT,UPDATE,DELETE')
    OR has_function_privilege('anon','public.center_trainers(uuid)','execute')
    OR has_function_privilege('anon','public.accept_center_trainer_invite(text)','execute')
    OR NOT has_function_privilege('anon','public.preview_center_trainer_invite(text,text)','execute')
  THEN RAISE EXCEPTION '외부 호출 권한 오류'; END IF;

  SET LOCAL ROLE authenticated;
  FOREACH who IN ARRAY ARRAY[other_manager,operator_id,member_user,other_coach] LOOP
    PERFORM set_config('request.jwt.claim.sub',who::text,true);
    BEGIN
      PERFORM public.center_trainers(a);
      RAISE EXCEPTION '담당자 외 명단 열람';
    EXCEPTION WHEN insufficient_privilege THEN NULL; END;
    BEGIN
      PERFORM public.center_issue_trainer_invite(a,'직원',address);
      RAISE EXCEPTION '담당자 외 초대 발급';
    EXCEPTION WHEN insufficient_privilege THEN NULL; END;
  END LOOP;
  PERFORM set_config('request.jwt.claim.sub',manager::text,true);
  FOREACH code IN ARRAY ARRAY['op','b','member','other','former'] LOOP
    BEGIN
      PERFORM public.center_issue_trainer_invite(a,'기존 계정',code||'@example.test');
      RAISE EXCEPTION '기존 소속 덮어쓰기';
    EXCEPTION WHEN SQLSTATE 'P1001' THEN NULL; END;
  END LOOP;
  invite:=public.center_issue_trainer_invite(a,' 새 코치 ',' COACH+1@EXAMPLE.TEST ');
  code:=invite->>'code';
  IF code NOT LIKE 'TRN-%' OR public.center_trainer_invites(a)::text LIKE '%'||code||'%'
     OR public.center_trainers(a)->'trainers'<>'[]'::jsonb
     OR public.preview_center_trainer_invite(code,'wrong@example.test') IS NOT NULL
     OR public.preview_center_admin_invite(code,address) IS NOT NULL
  THEN RAISE EXCEPTION '발급 전후 소속 또는 코드 노출 오류'; END IF;
  BEGIN
    PERFORM public.center_issue_trainer_invite(a,'중복',address);
    RAISE EXCEPTION '중복 발급 허용';
  EXCEPTION WHEN unique_violation THEN NULL; END;

  PERFORM set_config('request.jwt.claim.sub',other_manager::text,true);
  BEGIN
    PERFORM public.center_cancel_trainer_invite(b,(invite->>'id')::uuid);
    RAISE EXCEPTION '타 센터 초대 취소 허용';
  EXCEPTION WHEN serialization_failure THEN NULL; END;
  second:=public.center_issue_trainer_invite(b,'별개 초대',address);
  PERFORM public.center_cancel_trainer_invite(b,(second->>'id')::uuid);
  IF public.preview_center_trainer_invite(second->>'code',address) IS NOT NULL THEN
    RAISE EXCEPTION '취소 코드 사용'; END IF;
  PERFORM set_config('request.jwt.claim.sub',manager::text,true);
  invite:=public.center_issue_trainer_invite(a,'새 코치',address,(invite->>'id')::uuid);
  IF public.preview_center_trainer_invite(code,address) IS NOT NULL THEN
    RAISE EXCEPTION '재발급 이전 코드 사용'; END IF;
  code:=lower(invite->>'code');
  RESET ROLE;
  UPDATE public.admin_profiles SET deleted_at=now() WHERE user_id=manager;
  IF public.preview_center_trainer_invite(code,address) IS NOT NULL THEN
    RAISE EXCEPTION '해제된 관리자의 초대 사용'; END IF;
  UPDATE public.admin_profiles SET deleted_at=NULL WHERE user_id=manager;
  INSERT INTO auth.users(id,email) VALUES(coach,address);
  SET LOCAL ROLE authenticated;
  PERFORM set_config('request.jwt.claim.sub',coach::text,true);
  IF public.preview_center_trainer_invite(code,address) IS DISTINCT FROM '가 센터'
    OR public.accept_center_trainer_invite(code) IS NOT NULL THEN
    RAISE EXCEPTION '이메일 인증 전 수락'; END IF;
  RESET ROLE;
  UPDATE auth.users SET email_confirmed_at=now() WHERE id=coach;
  SET LOCAL ROLE authenticated;
  IF public.accept_center_trainer_invite(code) IS DISTINCT FROM a THEN RAISE EXCEPTION '수락 실패'; END IF;
  IF public.accept_center_trainer_invite(code) IS NOT NULL
    OR public.current_user_role()::text IS DISTINCT FROM 'trainer'
    OR public.current_admin_center_id() IS NOT NULL
    OR EXISTS(SELECT 1 FROM public.trainer_working_hours WHERE trainer_id=coach)
  THEN RAISE EXCEPTION '수락 또는 첫 등록 권한 오류'; END IF;
  INSERT INTO public.trainer_working_hours VALUES(coach,1,600,960);
  PERFORM set_config('request.jwt.claim.sub',manager::text,true);
  BEGIN
    PERFORM public.center_edit_trainer(a,other_coach,'타 센터 변경',NULL);
    RAISE EXCEPTION '타 센터 수정 허용';
  EXCEPTION WHEN serialization_failure THEN NULL; END;
  BEGIN
    PERFORM public.center_set_trainer_paused(a,former,false);
    RAISE EXCEPTION '기존 탈퇴자 복원 허용';
  EXCEPTION WHEN serialization_failure THEN NULL; END;
  PERFORM public.center_edit_trainer(a,coach,' 김코치 ','010-0000-0000');
  record_data:=public.center_trainers(a)->'trainers'->0;
  IF record_data->>'name' IS DISTINCT FROM '김코치' OR record_data->>'phone'<>'010-0000-0000'
    OR record_data->'hours'->0->>'start_minute'<>'600' THEN RAISE EXCEPTION '명단 조회 오류'; END IF;
  RESET ROLE;
  UPDATE public.member_profiles SET center_id=a,created_by_trainer_id=coach WHERE id=member_key;
  INSERT INTO public.pt_contracts(id,member_id,trainer_id,center_id,total_sessions,start_date)
    VALUES(contract,member_key,coach,a,5,current_date-10);
  SET LOCAL ROLE authenticated;
  BEGIN
    PERFORM public.center_set_trainer_paused(a,coach,true);
    RAISE EXCEPTION '유효 계약 무시';
  EXCEPTION WHEN SQLSTATE 'P1002' THEN NULL; END;
  RESET ROLE;
  UPDATE public.pt_contracts SET end_date=current_date-1 WHERE id=contract;
  INSERT INTO public.sessions(contract_id,status,scheduled_at) VALUES(contract,'scheduled',now()+interval '1 day');
  SET LOCAL ROLE authenticated;
  BEGIN
    PERFORM public.center_set_trainer_paused(a,coach,true);
    RAISE EXCEPTION '예정 수업 무시';
  EXCEPTION WHEN SQLSTATE 'P1002' THEN NULL; END;
  RESET ROLE;
  UPDATE public.sessions SET status='canceled' WHERE contract_id=contract;
  SET LOCAL ROLE authenticated;
  PERFORM public.center_set_trainer_paused(a,coach,true);
  PERFORM set_config('request.jwt.claim.sub',coach::text,true);
  IF NOT public.is_my_trainer_paused() OR public.current_user_role() IS NOT NULL
    OR public.is_member_of_trainer(member_key) OR EXISTS (SELECT 1 FROM public.pt_contracts WHERE id=contract)
    OR EXISTS (SELECT 1 FROM public.trainer_working_hours WHERE trainer_id=coach)
  THEN RAISE EXCEPTION '중지 후 업무 자료 열람'; END IF;
  PERFORM set_config('request.jwt.claim.sub',member_user::text,true);
  IF public.member_booking_availability(contract,current_date)->'minutes'<>'[]'::jsonb
  THEN RAISE EXCEPTION '중지 후 예약 가능'; END IF;
  RESET ROLE;
  BEGIN
    INSERT INTO public.sessions(contract_id,status,scheduled_at) VALUES(contract,'scheduled',now()+interval '2 days');
    RAISE EXCEPTION '중지 후 예약 생성';
  EXCEPTION WHEN insufficient_privilege THEN NULL; END;
  SET LOCAL ROLE authenticated;
  PERFORM set_config('request.jwt.claim.sub',manager::text,true);
  PERFORM public.center_set_trainer_paused(a,coach,false);
  PERFORM set_config('request.jwt.claim.sub',coach::text,true);
  IF public.is_my_trainer_paused() OR NOT EXISTS (SELECT 1 FROM public.trainer_working_hours WHERE trainer_id=coach)
    OR NOT EXISTS (SELECT 1 FROM public.sessions WHERE contract_id=contract AND status='canceled')
  THEN RAISE EXCEPTION '재개 후 이력 손실'; END IF;
  PERFORM set_config('request.jwt.claim.sub',manager::text,true);
  invite:=public.center_issue_trainer_invite(a,'센터장','a@example.test');
  IF public.accept_center_trainer_invite(invite->>'code') IS DISTINCT FROM a
  THEN RAISE EXCEPTION '같은 센터 관리자 겸직 실패'; END IF;
  BEGIN
    PERFORM public.center_set_trainer_paused(a,manager,true);
    RAISE EXCEPTION '관리자 중지 허용';
  EXCEPTION WHEN insufficient_privilege THEN NULL; END;
  invite:=public.center_issue_trainer_invite(a,'기한 검사','expired@example.test');
  RESET ROLE;
  UPDATE private.center_trainer_invites SET expires_at=now()-interval '1 hour'
    WHERE id=(invite->>'id')::uuid;
  IF public.preview_center_trainer_invite(invite->>'code','expired@example.test') IS NOT NULL THEN
    RAISE EXCEPTION '만료 초대 노출'; END IF;
END
$$;
ROLLBACK;
