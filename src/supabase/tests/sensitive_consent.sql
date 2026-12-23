-- 실제 동의 기록은 건드리지 않는다. 토큰별 정책과 동시 변경 방어까지 격리 DB에서 확인한다.
BEGIN;
DO $$
DECLARE
  coach uuid := gen_random_uuid();
  customer uuid := gen_random_uuid();
  guest uuid := gen_random_uuid();
  profile uuid := gen_random_uuid();
  contract uuid := gen_random_uuid();
  lesson uuid := gen_random_uuid();
  video uuid := gen_random_uuid();
  previous_time timestamptz;
  action text;
BEGIN
  IF has_function_privilege('anon','public.set_my_sensitive_consent(boolean,text,integer,uuid)','execute')
    OR has_function_privilege('authenticated','private.health_record_allowed(uuid,boolean)','execute')
    OR has_table_privilege('authenticated','public.user_consents','delete')
    OR has_column_privilege('authenticated','public.user_consents','sensitive_revision','insert')
    THEN RAISE EXCEPTION '민감정보 권한 오류'; END IF;
  INSERT INTO auth.users(id) VALUES(coach),(customer);
  INSERT INTO public.trainer_profiles(user_id,name) VALUES(coach,'담당');
  INSERT INTO public.member_profiles(id,user_id,name,created_by_trainer_id,offline_consent_confirmed_at)
    VALUES(profile,customer,'회원',coach,now()),(guest,NULL,'미가입',coach,now());
  INSERT INTO public.pt_contracts(id,member_id,trainer_id,total_sessions,start_date)
    VALUES(contract,profile,coach,5,current_date);
  INSERT INTO public.sessions(id,contract_id,scheduled_at,status) VALUES(lesson,contract,now(),'scheduled');
  SET LOCAL ROLE authenticated;
  PERFORM set_config('request.jwt.claim.sub',coach::text,true);
  IF public.can_record_member_health(profile) OR NOT public.can_record_member_health(guest)
    OR public.member_sensitive_consent(guest) THEN RAISE EXCEPTION '미가입 대면 확인과 가입 동의 혼동'; END IF;
  PERFORM set_config('request.jwt.claim.sub',customer::text,true);
  BEGIN
    PERFORM public.set_my_sensitive_consent(true,'2026-08-10',0,customer);
    RAISE EXCEPTION '필수 약관 자동 생성';
  EXCEPTION WHEN SQLSTATE 'PT409' THEN NULL; END;
  INSERT INTO public.user_consents(user_id,terms_version,privacy_version) VALUES(customer,'기존 약관','기존 정책');
  BEGIN
    PERFORM public.set_my_sensitive_consent(true,'과거',0,customer);
    RAISE EXCEPTION '유효하지 않은 동의 문구 허용';
  EXCEPTION WHEN SQLSTATE 'PT400' THEN NULL; END;
  PERFORM public.set_my_sensitive_consent(true,'2026-08-10',0,customer);
  SELECT sensitive_agreed_at INTO STRICT previous_time FROM public.user_consents;
  PERFORM public.set_my_sensitive_consent(true,'2026-08-10',1,customer);
  IF NOT EXISTS (SELECT 1 FROM public.user_consents WHERE sensitive_revision=1
    AND sensitive_agreed_at=previous_time) THEN RAISE EXCEPTION '중복 처리'; END IF;
  PERFORM set_config('request.jwt.claim.sub',coach::text,true);
  IF EXISTS (SELECT 1 FROM public.user_consents) OR NOT public.member_sensitive_consent(profile)
    THEN RAISE EXCEPTION '담당자 조회 범위 오류'; END IF;
  INSERT INTO public.class_videos(id,member_id,storage_path,session_id)
    VALUES(video,profile,profile::text||'/record.mp4',lesson);
  INSERT INTO public.body_measurements(member_id,weight_kg,measured_at) VALUES(profile,65,current_date);

  PERFORM set_config('request.jwt.claim.sub',customer::text,true);
  PERFORM public.set_my_sensitive_consent(false,NULL,1,customer);
  UPDATE public.user_consents SET sensitive_version='2026-08-10',sensitive_agreed_at=now();
  IF FOUND THEN RAISE EXCEPTION '동의 직접 변경 허용'; END IF;
  BEGIN
    DELETE FROM public.user_consents;
    RAISE EXCEPTION '철회 기록 삭제 허용';
  EXCEPTION WHEN insufficient_privilege THEN NULL; END;
  BEGIN
    PERFORM public.set_my_sensitive_consent(true,'2026-08-10',1,customer);
    RAISE EXCEPTION '옛 화면으로 재동의 허용';
  EXCEPTION WHEN SQLSTATE 'PT409' THEN NULL; END;
  PERFORM set_config('request.jwt.claim.sub',coach::text,true);
  IF public.member_sensitive_consent(profile) OR public.can_record_member_health(profile)
    THEN RAISE EXCEPTION '대면 확인으로 철회 우회'; END IF;
  FOREACH action IN ARRAY ARRAY[
    format('INSERT INTO public.body_assessments(member_id,photos) VALUES(%L,''{}'')',profile),
    format('INSERT INTO public.class_videos(member_id,storage_path) VALUES(%L,''blocked'')',profile),
    format('INSERT INTO public.class_video_marks(video_id,t_ms,body_part,comment,created_by)
            VALUES(%L,1,''knee'',''새 지적'',%L)',video,coach),
    format('INSERT INTO public.member_conditions(member_id,code,source,recorded_by)
            VALUES(%L,''custom'',''trainer_observation'',%L)',profile,coach),
    format('UPDATE public.body_measurements SET weight_kg=66 WHERE member_id=%L',profile),
    format('UPDATE public.member_profiles SET body_features=''새 기록'' WHERE id=%L',profile)
  ] LOOP
    BEGIN
      EXECUTE action;
      RAISE EXCEPTION '철회 후 기록 허용';
    EXCEPTION WHEN SQLSTATE 'PT403' THEN NULL; END;
  END LOOP;
  BEGIN
    PERFORM public.save_session_record(lesson,jsonb_build_object('scheduled_at',now(),'status','done'),
      '{"pain":"새 기록","exercises":[]}');
    RAISE EXCEPTION '통증 기록 허용';
  EXCEPTION WHEN SQLSTATE 'PT403' THEN NULL; END;
  IF NOT EXISTS (SELECT 1 FROM public.sessions WHERE id=lesson AND status='scheduled')
    OR EXISTS (SELECT 1 FROM public.session_records WHERE session_id=lesson)
    THEN RAISE EXCEPTION '기록 거절 후 횟수 차감'; END IF;
  PERFORM public.save_session_record(lesson,jsonb_build_object('scheduled_at',now(),'status','done'),
    '{"exercises":[{"name":"운동"}]}');
  IF NOT EXISTS (SELECT 1 FROM public.sessions WHERE id=lesson AND status='done')
    THEN RAISE EXCEPTION '일반 수업 기록 실패'; END IF;
  DELETE FROM public.sessions WHERE id=lesson;
  IF NOT EXISTS (SELECT 1 FROM public.class_videos WHERE id=video AND session_id IS NULL)
    THEN RAISE EXCEPTION '기존 영상 연결 해제 실패'; END IF;
  DELETE FROM public.body_measurements WHERE member_id=profile;
  IF NOT FOUND THEN RAISE EXCEPTION '기존 기록 삭제 실패'; END IF;
  PERFORM set_config('request.jwt.claim.sub',customer::text,true);
  PERFORM public.set_my_sensitive_consent(true,'2026-08-10',2,customer);
  IF NOT EXISTS (SELECT 1 FROM public.user_consents WHERE terms_version='기존 약관' AND privacy_version='기존 정책'
    AND sensitive_agreed_at>=sensitive_withdrawn_at AND sensitive_revision=3)
    THEN RAISE EXCEPTION '재동의 후 약관·시각 오류'; END IF;
END;
$$;
ROLLBACK;
