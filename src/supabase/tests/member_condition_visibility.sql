-- 격리 DB에서 회원 조회와 담당자 전용 조회를 각각 검사하고 테스트 행은 모두 되돌린다.
BEGIN;
DO $$
DECLARE
  home uuid := gen_random_uuid();
  coach uuid := gen_random_uuid();
  colleague uuid := gen_random_uuid();
  customer uuid := gen_random_uuid();
  other_customer uuid := gen_random_uuid();
  profile uuid := gen_random_uuid();
  item uuid;
BEGIN
  INSERT INTO auth.users(id) VALUES (coach),(colleague),(customer),(other_customer);
  -- 건강 기록을 입력하는 회원은 가입 시 별도 동의를 한 상태로 준비한다.
  INSERT INTO public.user_consents(user_id,terms_version,privacy_version,sensitive_version)
    VALUES(customer,'약관','정책','2026-08-10');
  INSERT INTO public.centers(id,name) VALUES (home,'체형 설명 검증');
  INSERT INTO public.trainer_profiles(user_id,center_id,name) VALUES
    (coach,home,'담당자'),(colleague,home,'같은 센터 관리자');
  INSERT INTO public.admin_profiles(user_id,center_id,name) VALUES (colleague,home,'관리자');
  INSERT INTO public.member_profiles(id,user_id,center_id,name,created_by_trainer_id)
    VALUES (profile,customer,home,'회원',coach),
           (gen_random_uuid(),other_customer,home,'다른 회원',coach);
  INSERT INTO public.pt_contracts(member_id,trainer_id,total_sessions,start_date)
    VALUES (profile,coach,10,current_date);

  IF has_function_privilege('anon','public.trainer_member_conditions(uuid)','execute')
    OR has_column_privilege('authenticated','public.member_conditions','trainer_note','select')
    OR has_column_privilege('anon','public.member_conditions','trainer_note','select')
  THEN RAISE EXCEPTION '비공개 메모 열람 권한 오류'; END IF;
  SET LOCAL ROLE authenticated;
  PERFORM set_config('request.jwt.claim.sub',coach::text,true);
  INSERT INTO public.member_conditions(member_id,code,source,member_note,trainer_note,recorded_by)
    VALUES(profile,'custom','trainer_observation','공개 설명','비공개 메모',coach) RETURNING id INTO item;
  IF NOT EXISTS (SELECT 1 FROM public.trainer_member_conditions(profile)
    WHERE id=item AND trainer_note='비공개 메모' AND member_note='공개 설명')
  THEN RAISE EXCEPTION '담당자 확인 실패'; END IF;

  PERFORM set_config('request.jwt.claim.sub',customer::text,true);
  IF NOT EXISTS (SELECT 1 FROM public.member_conditions WHERE id=item AND member_note='공개 설명')
    OR EXISTS (SELECT 1 FROM public.trainer_member_conditions(profile))
  THEN RAISE EXCEPTION '회원 본인 공개 범위 오류'; END IF;
  BEGIN
    PERFORM trainer_note FROM public.member_conditions WHERE id=item;
    RAISE EXCEPTION '회원이 전용 메모를 직접 읽을 수 있음';
  EXCEPTION WHEN insufficient_privilege THEN NULL; END;
  PERFORM set_config('request.jwt.claim.sub',other_customer::text,true);
  IF EXISTS (SELECT 1 FROM public.member_conditions WHERE id=item)
    OR EXISTS (SELECT 1 FROM public.trainer_member_conditions(profile))
  THEN RAISE EXCEPTION '다른 회원의 설명이 노출됨'; END IF;
  PERFORM set_config('request.jwt.claim.sub',colleague::text,true);
  IF EXISTS (SELECT 1 FROM public.trainer_member_conditions(profile))
  THEN RAISE EXCEPTION '담당하지 않는 센터 관리자에게 전용 메모 노출'; END IF;

  PERFORM public.handover_member(profile,coach,colleague,
    (SELECT data->>'revision' FROM jsonb_array_elements(public.admin_handover_overview()->'members') data
      WHERE data->>'id'=profile::text));
  IF EXISTS (SELECT 1 FROM public.trainer_member_conditions(profile))
  THEN RAISE EXCEPTION '인계된 과거 특이사항 노출'; END IF;
  PERFORM set_config('request.jwt.claim.sub',coach::text,true);
  IF EXISTS (SELECT 1 FROM public.trainer_member_conditions(profile))
    OR NOT EXISTS (SELECT 1 FROM public.member_notes WHERE member_id=profile AND content LIKE '%비공개 메모')
  THEN RAISE EXCEPTION '이전 담당자 메모 보존 오류'; END IF;
  PERFORM set_config('request.jwt.claim.sub',customer::text,true);
  IF NOT EXISTS (SELECT 1 FROM public.member_conditions WHERE id=item AND member_note='공개 설명' AND active)
    OR EXISTS (SELECT 1 FROM public.member_notes WHERE member_id=profile)
  THEN RAISE EXCEPTION '인계 후 공개 범위 오류'; END IF;
END;
$$;
ROLLBACK;
