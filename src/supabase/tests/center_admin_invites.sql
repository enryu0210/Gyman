-- 격리 DB 전용. 실제 메일을 보내거나 다른 센터의 계정을 변경하지 않는다.
BEGIN;
DO $$
DECLARE
  op uuid := gen_random_uuid();
  manager uuid := gen_random_uuid();
  coach uuid := gen_random_uuid();
  invitee uuid := gen_random_uuid();
  other_user uuid := gen_random_uuid();
  member_id uuid := gen_random_uuid();
  center_a uuid;
  center_b uuid := gen_random_uuid();
  ticket jsonb;
  pending jsonb;
  code text;
  email text;
  actor uuid;
BEGIN
  INSERT INTO auth.users(id,email,email_confirmed_at) VALUES
    (op,'operator@example.test',now()),(manager,'manager@example.test',now()),
    (coach,'coach@example.test',now()),(other_user,'other@example.test',now()),
    (member_id,'member@example.test',now());
  INSERT INTO public.centers(id,name) VALUES(center_b,'나 센터');
  INSERT INTO public.admin_profiles(user_id,center_id,name,is_service_operator)
    VALUES(op,NULL,'운영자',true),(manager,center_b,'기존 센터장',false);
  INSERT INTO public.trainer_profiles(user_id,center_id,name) VALUES (coach,center_b,'트레이너');
  INSERT INTO public.member_profiles(user_id,center_id,name,created_by_trainer_id)
    VALUES (member_id,center_b,'회원',coach);
  IF has_table_privilege('authenticated','private.center_admin_invites','SELECT,INSERT,UPDATE,DELETE')
     OR has_function_privilege('anon','public.operator_issue_admin_invite(uuid,text,text,uuid)','execute')
     OR has_function_privilege('anon','public.accept_center_admin_invite(text)','execute')
     OR NOT has_function_privilege('anon','public.preview_center_admin_invite(text,text)','execute')
  THEN RAISE EXCEPTION '초대 테이블이나 함수의 접근 권한 오류'; END IF;

  SET LOCAL ROLE authenticated;
  PERFORM set_config('request.jwt.claim.sub',op::text,true);
  center_a := public.operator_add_center('가 센터');
  ticket := public.operator_issue_admin_invite(center_a,' 신규 담당자 ','  ADMIN+1@Example.test ');
  code := ticket->>'code';
  IF code NOT LIKE 'ADM-%' OR public.operator_admin_invites(center_a)::text LIKE '%'||code||'%'
     OR public.operator_admin_invites(center_a)->>'manager_count' <> '0'
  THEN RAISE EXCEPTION '원문 재노출 또는 수락 전 권한 생성'; END IF;
  BEGIN
    PERFORM public.operator_issue_admin_invite(center_b,'중복','admin+1@example.test');
    RAISE EXCEPTION '타 센터 중복 발급';
  EXCEPTION WHEN unique_violation THEN NULL; END;
  FOREACH email IN ARRAY ARRAY['operator','manager','coach','member'] LOOP
    BEGIN
      PERFORM public.operator_issue_admin_invite(center_a,'권한 충돌',email||'@example.test');
      RAISE EXCEPTION '기존 권한 충돌 허용';
    EXCEPTION WHEN SQLSTATE 'P1001' THEN NULL; END;
  END LOOP;
  FOREACH actor IN ARRAY ARRAY[manager,coach,member_id,other_user] LOOP
    PERFORM set_config('request.jwt.claim.sub',actor::text,true);
    BEGIN
      PERFORM public.operator_issue_admin_invite(center_a,'권한 없음','test@example.test');
      RAISE EXCEPTION '운영자 외 초대 발급';
    EXCEPTION WHEN insufficient_privilege THEN NULL; END;
    BEGIN
      PERFORM public.operator_cancel_admin_invite((ticket->>'id')::uuid);
      RAISE EXCEPTION '운영자 외 취소';
    EXCEPTION WHEN insufficient_privilege THEN NULL; END;
    BEGIN
      PERFORM public.operator_admin_invites(center_a);
      RAISE EXCEPTION '초대 명단 노출';
    EXCEPTION WHEN insufficient_privilege THEN NULL; END;
    IF public.accept_center_admin_invite(code) IS NOT NULL THEN
      RAISE EXCEPTION '다른 주소로 수락'; END IF;
  END LOOP;
  SET LOCAL ROLE anon;
  IF public.preview_center_admin_invite(code,'admin+1@example.test') IS DISTINCT FROM '가 센터'
     OR public.preview_center_admin_invite(code,'other@example.test') IS NOT NULL
  THEN RAISE EXCEPTION '가입 전 미리보기 오류'; END IF;
  RESET ROLE;
  INSERT INTO auth.users(id,email) VALUES (invitee,'admin+1@example.test');
  SET LOCAL ROLE authenticated;
  PERFORM set_config('request.jwt.claim.sub',invitee::text,true);
  IF public.accept_center_admin_invite(code) IS NOT NULL THEN RAISE EXCEPTION '미인증 수락'; END IF;
  RESET ROLE;
  UPDATE auth.users SET email_confirmed_at=now() WHERE id=invitee;
  SET LOCAL ROLE authenticated;
  PERFORM set_config('request.jwt.claim.sub',op::text,true);
  ticket := public.operator_issue_admin_invite(center_a,'신규 담당자','admin+1@example.test',(ticket->>'id')::uuid);
  PERFORM set_config('request.jwt.claim.sub',invitee::text,true);
  IF public.accept_center_admin_invite(code) IS NOT NULL THEN RAISE EXCEPTION '이전 코드 재사용'; END IF;
  code := ticket->>'code';
  IF public.accept_center_admin_invite(lower(code)) IS DISTINCT FROM center_a THEN
    RAISE EXCEPTION '초대 수락 실패'; END IF;
  -- STABLE 권한 함수는 앞 문장이 저장한 프로필을 다음 문장에서 확인한다.
  IF public.current_admin_center_id() IS DISTINCT FROM center_a
     OR NOT EXISTS (SELECT 1 FROM public.admin_profiles WHERE user_id=invitee AND NOT is_service_operator)
     OR EXISTS (SELECT 1 FROM public.centers WHERE id=center_b)
     OR public.accept_center_admin_invite(code) IS NOT NULL
  THEN RAISE EXCEPTION '센터 연결·격리·일회성 오류'; END IF;
  PERFORM set_config('request.jwt.claim.sub',op::text,true);
  IF public.operator_admin_invites(center_a)->>'manager_count' <> '1' THEN
    RAISE EXCEPTION '실제 관리자 수 오류'; END IF;
  BEGIN
    PERFORM public.operator_cancel_admin_invite((ticket->>'id')::uuid);
    RAISE EXCEPTION '수락 후 취소 허용';
  EXCEPTION WHEN serialization_failure THEN NULL; END;
  ticket := public.operator_issue_admin_invite(center_b,'코치','coach@example.test');
  PERFORM set_config('request.jwt.claim.sub',coach::text,true);
  IF public.accept_center_admin_invite(ticket->>'code') IS DISTINCT FROM center_b
     OR public.current_user_role()::text <> 'trainer'
  THEN RAISE EXCEPTION '동일 센터 겸직 연결 실패'; END IF;

  PERFORM set_config('request.jwt.claim.sub',op::text,true);
  pending := public.operator_issue_admin_invite(center_b,'취소','other@example.test');
  PERFORM public.operator_cancel_admin_invite((pending->>'id')::uuid);
  ticket := public.operator_issue_admin_invite(center_b,'만료','other@example.test');
  RESET ROLE;
  UPDATE private.center_admin_invites SET expires_at=now()-interval '1 minute' WHERE id=(ticket->>'id')::uuid;
  SET LOCAL ROLE authenticated;
  PERFORM set_config('request.jwt.claim.sub',other_user::text,true);
  IF public.accept_center_admin_invite(pending->>'code') IS NOT NULL
     OR public.accept_center_admin_invite(ticket->>'code') IS NOT NULL
  THEN RAISE EXCEPTION '취소·만료 초대 수락'; END IF;
  PERFORM set_config('request.jwt.claim.sub',op::text,true);
  ticket := public.operator_issue_admin_invite(center_a,'발급자 해제','other@example.test');
  RESET ROLE;
  UPDATE public.admin_profiles SET deleted_at=now() WHERE user_id=op;
  SET LOCAL ROLE authenticated;
  PERFORM set_config('request.jwt.claim.sub',other_user::text,true);
  IF public.accept_center_admin_invite(ticket->>'code') IS NOT NULL THEN
    RAISE EXCEPTION '해제된 운영자의 초대를 수락함'; END IF;
END $$;
ROLLBACK;
