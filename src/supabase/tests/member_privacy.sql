-- 격리된 DB 전용. 실제 계정과 관계없는 UUID만 만들고 모든 변경을 되돌린다.
BEGIN;
DO $$
DECLARE
  coach uuid := gen_random_uuid();
  customer uuid := gen_random_uuid();
  replacement uuid := gen_random_uuid();
  old_profile uuid := gen_random_uuid();
  member uuid;
  contract uuid;
  first_confirmation timestamptz;
  old_code text;
BEGIN
  IF has_function_privilege('authenticated','public.prepare_member_deletion(uuid,text,text)','execute')
     OR has_function_privilege('anon','public.prepare_member_deletion(uuid,text,text)','execute') THEN
    RAISE EXCEPTION '클라이언트 탈퇴 처리 권한이 과도함';
  END IF;
  INSERT INTO auth.users(id) VALUES (coach),(customer),(replacement);
  UPDATE auth.users SET email='member@example.invalid',email_confirmed_at=now() WHERE id=customer;
  INSERT INTO public.trainer_profiles(user_id,name) VALUES (coach,'담당');
  INSERT INTO public.member_profiles(id,name,created_by_trainer_id) VALUES(old_profile,'기존',coach);

  SET LOCAL ROLE authenticated;
  PERFORM set_config('request.jwt.claim.sub',coach::text,true);
  BEGIN
    INSERT INTO public.member_profiles(name) VALUES ('동의 없음');
    RAISE EXCEPTION '동의 없는 회원 등록';
  EXCEPTION WHEN check_violation THEN NULL;
  END;
  UPDATE public.member_profiles SET offline_consent_confirmed_at=now() WHERE id=old_profile;
  UPDATE public.member_profiles SET name='기존 수정' WHERE id=old_profile;
  IF NOT EXISTS (SELECT 1 FROM public.member_profiles WHERE id=old_profile
      AND offline_consent_confirmed_at IS NOT NULL AND offline_consent_confirmed_by=coach) THEN
    RAISE EXCEPTION '기존 회원 동의 이력 누락';
  END IF;
  BEGIN
    UPDATE public.member_profiles SET offline_consent_confirmed_at=NULL WHERE id=old_profile;
    RAISE EXCEPTION '동의 확인 이력 삭제 허용';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;
  INSERT INTO public.member_profiles(name,phone,offline_consent_confirmed_at,offline_consent_confirmed_by)
    VALUES ('신규','000',now(),replacement)
    RETURNING id,invite_code,offline_consent_confirmed_at INTO member,old_code,first_confirmation;
  IF old_code IS NOT NULL THEN RAISE EXCEPTION '회원 명단에 초대 코드가 남음'; END IF;
  old_code := public.issue_member_invite(member,'member@example.invalid');
  IF first_confirmation IS NULL OR NOT EXISTS (SELECT 1 FROM public.member_profiles
      WHERE id=member AND offline_consent_confirmed_by=coach) THEN
    RAISE EXCEPTION '신규 회원 확인자 위조 가능';
  END IF;
  INSERT INTO public.pt_contracts(member_id,trainer_id,total_sessions,start_date)
    VALUES(member,coach,10,current_date) RETURNING id INTO contract;
  INSERT INTO public.sessions(contract_id,scheduled_at,status) VALUES(contract,now(),'done');
  PERFORM set_config('request.jwt.claim.sub',customer::text,true);
  IF public.claim_member_profile(old_code) IS DISTINCT FROM member THEN RAISE EXCEPTION '연결 실패'; END IF;
  INSERT INTO public.user_consents(user_id,terms_version,privacy_version) VALUES(customer,'약관','정책');
  UPDATE public.member_profiles SET ai_consent_member_optout=true WHERE id=member;
  IF NOT FOUND THEN RAISE EXCEPTION '회원의 AI 거부가 반영되지 않음'; END IF;
  BEGIN
    UPDATE public.member_profiles SET ai_consent=true WHERE id=member;
    RAISE EXCEPTION '트레이너 확인값을 회원이 변경';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;
  INSERT INTO public.self_workout_logs(workout) VALUES ('걷기');
  INSERT INTO public.messages(sender_id,receiver_id,content) VALUES (customer,coach,'질문');
  PERFORM set_config('request.jwt.claim.sub',coach::text,true);
  INSERT INTO public.messages(sender_id,receiver_id,content) VALUES (coach,customer,'답변');
  PERFORM set_config('request.jwt.claim.sub','',true);
  SET LOCAL ROLE service_role;
  BEGIN
    PERFORM public.prepare_member_deletion(coach,NULL,NULL);
    RAISE EXCEPTION '트레이너 탈퇴 허용';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;
  PERFORM public.prepare_member_deletion(customer,'테스트',NULL);
  PERFORM public.prepare_member_deletion(customer,'재시도',NULL);
  RESET ROLE;
  DELETE FROM auth.users WHERE id=customer;
  IF EXISTS (SELECT 1 FROM public.messages WHERE customer IN (sender_id,receiver_id))
    OR EXISTS (SELECT 1 FROM public.self_workout_logs WHERE member_id=member)
    OR EXISTS (SELECT 1 FROM public.user_consents WHERE user_id=customer)
    OR (SELECT count(*) FROM public.account_deletion_logs WHERE deleted_user_id=customer) <> 1
    OR NOT EXISTS (SELECT 1 FROM public.member_profiles WHERE id=member AND deleted_at IS NOT NULL
      AND user_id IS NULL AND phone IS NULL AND name='(탈퇴한 회원)' AND invite_code IS NULL)
    OR NOT EXISTS (SELECT 1 FROM public.v_contract_status WHERE contract_id=contract AND remaining_sessions=9)
  THEN RAISE EXCEPTION '탈퇴 삭제·보존 범위 또는 재시도 오류'; END IF;
  SET LOCAL ROLE authenticated;
  PERFORM set_config('request.jwt.claim.sub',replacement::text,true);
  IF public.claim_member_profile(old_code) IS NOT NULL OR EXISTS (SELECT 1 FROM public.sessions) THEN
    RAISE EXCEPTION '재가입 후 과거 이력 노출';
  END IF;
END;
$$;
ROLLBACK;
