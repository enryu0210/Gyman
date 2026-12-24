-- 가상 사용자만 있는 격리 서버에서 실행한다. 인계와 재인계까지 한 뒤 전부 되돌린다.
BEGIN;
CREATE FUNCTION pg_temp.revision_of(member uuid) RETURNS text LANGUAGE sql AS $$
  SELECT row->>'revision' FROM jsonb_array_elements(public.admin_handover_overview()->'members') row
  WHERE row->>'id'=member::text;
$$;

DO $$
DECLARE
  home uuid := gen_random_uuid();
  away uuid := gen_random_uuid();
  admin_id uuid := gen_random_uuid();
  outsider uuid := gen_random_uuid();
  previous_id uuid := gen_random_uuid();
  next_id uuid := gen_random_uuid();
  retired uuid := gen_random_uuid();
  customer uuid := gen_random_uuid();
  member uuid := gen_random_uuid();
  guest uuid := gen_random_uuid();
  other_member uuid := gen_random_uuid();
  contract uuid := gen_random_uuid();
  another uuid := gen_random_uuid();
  other_contract uuid := gen_random_uuid();
  lesson uuid := gen_random_uuid();
  slot uuid := gen_random_uuid();
  collision uuid := gen_random_uuid();
  day_start timestamptz := date_trunc('day',now()) + interval '7 days';
  revision text;
  event uuid;
  old_code text;
BEGIN
  INSERT INTO auth.users(id) VALUES (admin_id),(outsider),(previous_id),(next_id),(retired),(customer);
  -- 건강 기록을 입력하는 회원은 가입 시 별도 동의를 한 상태로 준비한다.
  INSERT INTO public.user_consents(user_id,terms_version,privacy_version,sensitive_version)
    VALUES(customer,'약관','정책','2026-08-10');
  INSERT INTO public.centers(id,name) VALUES (home,'본점'),(away,'다른 센터');
  INSERT INTO public.admin_profiles(user_id,center_id,name)
    VALUES (admin_id,home,'관리자'),(outsider,away,'타 센터');
  INSERT INTO public.trainer_profiles(user_id,center_id,name)
    VALUES (previous_id,home,'기존'),(next_id,home,'신규'),(retired,home,'퇴사'),(outsider,away,'외부');
  UPDATE public.trainer_profiles SET deleted_at=now() WHERE user_id=retired;
  INSERT INTO public.member_profiles(id,user_id,center_id,name,created_by_trainer_id)
    VALUES (member,customer,home,'회원',previous_id),(guest,NULL,home,'미가입',previous_id),
           (other_member,NULL,home,'다른 회원',next_id);
  UPDATE public.member_profiles SET offline_consent_confirmed_at=now() WHERE id=guest;
  INSERT INTO public.pt_contracts(id,member_id,trainer_id,total_sessions,start_date,memo)
    VALUES (contract,member,previous_id,10,current_date,'계약 비고'),
           (another,member,previous_id,5,current_date,NULL),
           (other_contract,other_member,next_id,8,current_date,NULL);
  INSERT INTO public.sessions(id,contract_id,scheduled_at,status,recorded_by_trainer_id)
    VALUES (lesson,contract,now(),'done',previous_id),
           (slot,another,day_start,'scheduled',NULL),
           (collision,other_contract,day_start+interval '40 minutes','scheduled',NULL);
  INSERT INTO public.session_records(session_id,condition,next_memo) VALUES (lesson,'good','원래 전용 메모');
  INSERT INTO public.member_conditions(member_id,code,source,trainer_note,recorded_by)
    VALUES(member,'test','trainer_observation','트레이너만',previous_id);
  INSERT INTO public.body_measurements(member_id,weight_kg,measured_at) VALUES (member,68,current_date);
  INSERT INTO public.body_assessments(member_id,photos,trainer_comment) VALUES (member,'{}','확인 완료');
  INSERT INTO public.class_videos(member_id,storage_path) VALUES (member,member::text||'/video.mp4');
  INSERT INTO public.self_workout_logs(member_id,workout) VALUES (member,'개인 운동');
  INSERT INTO public.member_notes(member_id,trainer_id,content) VALUES (member,previous_id,'비공개');
  INSERT INTO public.messages(sender_id,receiver_id,content) VALUES (previous_id,customer,'이전 대화');
  INSERT INTO public.outgoing_notifications(trainer_id,target_member_id,trigger_type,content,scheduled_for)
    VALUES (previous_id,member,'manual','이전 초안',now());

  IF has_function_privilege('anon','public.handover_member(uuid,uuid,uuid,text)','execute')
      OR has_function_privilege('authenticated','private.keep_trainer_notes(uuid,uuid)','execute')
      OR has_table_privilege('authenticated','private.member_handovers','select')
      OR has_column_privilege('authenticated','public.member_profiles','assigned_trainer_id','update')
      OR has_column_privilege('authenticated','public.messages','image_path','update')
      OR NOT has_column_privilege('authenticated','public.messages','read_at','update')
  THEN RAISE EXCEPTION '인계 권한 범위 오류'; END IF;
  SET LOCAL ROLE authenticated;
  PERFORM set_config('request.jwt.claim.sub',previous_id::text,true);
  old_code := public.issue_member_invite(guest,'guest@example.invalid');
  BEGIN
    PERFORM public.admin_handover_overview();
    RAISE EXCEPTION '일반 트레이너의 관리자 조회';
  EXCEPTION WHEN SQLSTATE 'PT403' THEN NULL; END;
  PERFORM set_config('request.jwt.claim.sub',outsider::text,true);
  IF pg_temp.revision_of(member) IS NOT NULL THEN RAISE EXCEPTION '다른 센터 회원 노출'; END IF;
  BEGIN
    PERFORM public.handover_member(member,previous_id,next_id,'가짜');
    RAISE EXCEPTION '다른 센터 관리자의 인계';
  EXCEPTION WHEN SQLSTATE 'PT403' THEN NULL; END;

  PERFORM set_config('request.jwt.claim.sub',admin_id::text,true);
  revision := pg_temp.revision_of(member);
  IF revision IS NULL THEN RAISE EXCEPTION '조회 실패'; END IF;
  BEGIN
    PERFORM public.handover_member(member,previous_id,previous_id,revision);
    RAISE EXCEPTION '본인에게 인계';
  EXCEPTION WHEN SQLSTATE 'PT400' THEN NULL; END;
  BEGIN
    PERFORM public.handover_member(member,previous_id,retired,revision);
    RAISE EXCEPTION '퇴사자에게 인계';
  EXCEPTION WHEN SQLSTATE 'PT403' THEN NULL; END;
  BEGIN
    PERFORM public.handover_member(member,previous_id,outsider,revision);
    RAISE EXCEPTION '타 센터로 인계';
  EXCEPTION WHEN SQLSTATE 'PT403' THEN NULL; END;
  BEGIN
    PERFORM public.handover_member(member,previous_id,next_id,revision);
    RAISE EXCEPTION '겹치는 수업 인계';
  EXCEPTION WHEN SQLSTATE 'PT409' THEN NULL; END;
  RESET ROLE;
  IF EXISTS (SELECT 1 FROM private.member_handovers WHERE member_id=member)
    OR NOT EXISTS (SELECT 1 FROM public.session_records WHERE session_id=lesson AND next_memo IS NOT NULL)
    OR EXISTS (SELECT 1 FROM public.pt_contracts WHERE member_id=member AND trainer_id<>previous_id)
  THEN RAISE EXCEPTION '충돌 시 일부만 변경됨'; END IF;

  UPDATE public.sessions SET scheduled_at=day_start+interval '50 minutes' WHERE id=collision;
  UPDATE public.pt_contracts SET trainer_id=next_id WHERE id=another;
  SET LOCAL ROLE authenticated;
  BEGIN
    PERFORM public.handover_member(member,previous_id,next_id,pg_temp.revision_of(member));
    RAISE EXCEPTION '담당자가 섞인 계약 일괄 인계';
  EXCEPTION WHEN SQLSTATE 'PT422' THEN NULL; END;
  RESET ROLE;
  UPDATE public.pt_contracts SET trainer_id=previous_id WHERE id=another;
  UPDATE public.pt_contracts SET total_sessions=11 WHERE id=contract;
  SET LOCAL ROLE authenticated;
  BEGIN
    PERFORM public.handover_member(member,previous_id,next_id,revision);
    RAISE EXCEPTION '예전 화면으로 변경 허용';
  EXCEPTION WHEN SQLSTATE 'PT409' THEN NULL; END;
  revision := pg_temp.revision_of(member);
  event := public.handover_member(member,previous_id,next_id,revision);
  BEGIN
    PERFORM public.handover_member(member,previous_id,next_id,revision);
    RAISE EXCEPTION '중복 요청 허용';
  EXCEPTION WHEN SQLSTATE 'PT409' THEN NULL; END;
  PERFORM public.handover_member(guest,previous_id,next_id,pg_temp.revision_of(guest));

  PERFORM set_config('request.jwt.claim.sub',previous_id::text,true);
  IF EXISTS(SELECT 1 FROM public.member_profiles WHERE id IN (member,guest))
    OR EXISTS(SELECT 1 FROM public.pt_contracts WHERE member_id=member)
    OR EXISTS(SELECT 1 FROM public.sessions WHERE id=slot)
    OR EXISTS(SELECT 1 FROM public.outgoing_notifications WHERE target_member_id=member)
    OR (SELECT count(*) FROM public.member_notes WHERE member_id=member)<>4
  THEN RAISE EXCEPTION '이전 담당자 접근 범위 오류'; END IF;
  BEGIN
    INSERT INTO public.pt_contracts(member_id,trainer_id,total_sessions,start_date)
      VALUES (member,previous_id,10,current_date);
    RAISE EXCEPTION '이전 담당자 계약 생성 허용';
  EXCEPTION WHEN insufficient_privilege THEN NULL; END;

  PERFORM set_config('request.jwt.claim.sub',next_id::text,true);
  IF (SELECT count(*) FROM public.v_trainer_members WHERE id IN (member,guest)) <> 2
    OR public.verify_invite_code(old_code,'guest@example.invalid')
    OR NOT EXISTS (SELECT 1 FROM public.member_profiles WHERE id=guest AND invite_code IS NULL)
    OR (SELECT sum(remaining_sessions) FROM public.v_contract_status WHERE member_id=member) <> 15
    OR NOT EXISTS (SELECT 1 FROM public.session_records WHERE session_id=lesson AND condition='good' AND next_memo IS NULL)
    OR NOT EXISTS (SELECT 1 FROM public.sessions WHERE id=lesson AND recorded_by_trainer_id=previous_id)
    OR EXISTS (SELECT 1 FROM public.member_conditions WHERE member_id=member)
    OR EXISTS (SELECT 1 FROM public.body_assessments WHERE member_id=member)
    OR EXISTS (SELECT 1 FROM public.body_measurements WHERE member_id=member)
    OR EXISTS (SELECT 1 FROM public.class_videos WHERE member_id=member)
    OR EXISTS (SELECT 1 FROM public.self_workout_logs WHERE member_id=member)
    OR EXISTS (SELECT 1 FROM public.member_notes WHERE member_id=member)
    OR EXISTS (SELECT 1 FROM public.messages WHERE sender_id=previous_id)
    OR EXISTS (SELECT 1 FROM public.pt_contracts WHERE member_id=member AND memo IS NOT NULL)
  THEN RAISE EXCEPTION '새 담당자 자료 승계 오류'; END IF;
  INSERT INTO public.member_conditions(member_id,code,source,recorded_by)
    VALUES(member,'test','medical',next_id);
  INSERT INTO public.body_measurements(member_id,weight_kg,measured_at) VALUES(member,67,current_date);
  IF (SELECT count(*) FROM public.member_conditions WHERE member_id=member)<>1
    OR (SELECT count(*) FROM public.body_measurements WHERE member_id=member)<>1
  THEN RAISE EXCEPTION '인계 이후 새 기록 등록 오류'; END IF;
  UPDATE public.member_profiles SET offline_consent_confirmed_at=now() WHERE id=guest;
  IF NOT FOUND THEN RAISE EXCEPTION '미가입 회원 동의 확인 실패'; END IF;
  PERFORM set_config('request.jwt.claim.sub',customer::text,true);
  IF NOT public.are_chat_peers(customer,next_id) OR public.are_chat_peers(customer,previous_id)
    OR (SELECT count(*) FROM public.pt_contracts WHERE trainer_id=next_id)<>2
    OR (SELECT count(*) FROM public.member_conditions WHERE member_id=member AND active)<>2
    OR (SELECT count(*) FROM public.body_measurements WHERE member_id=member)<>2
    OR NOT EXISTS (SELECT 1 FROM public.body_assessments WHERE member_id=member)
    OR NOT EXISTS (SELECT 1 FROM public.class_videos WHERE member_id=member)
    OR NOT EXISTS (SELECT 1 FROM public.self_workout_logs WHERE member_id=member)
  THEN RAISE EXCEPTION '회원 연결 오류'; END IF;
  RESET ROLE;
  IF NOT EXISTS (SELECT 1 FROM private.booking_slots WHERE session_id=slot AND trainer_id=next_id)
    OR NOT EXISTS (SELECT 1 FROM public.outgoing_notifications WHERE target_member_id=member AND status='canceled')
    OR NOT EXISTS (SELECT 1 FROM private.member_handovers WHERE id=event AND actor_id=admin_id AND remaining=15 AND bookings=1)
  THEN RAISE EXCEPTION '인계 이력·선점 오류'; END IF;
  SET LOCAL ROLE authenticated;
  PERFORM set_config('request.jwt.claim.sub',admin_id::text,true);
  PERFORM public.handover_member(member,next_id,previous_id,pg_temp.revision_of(member));
  IF pg_temp.revision_of(member)=revision THEN RAISE EXCEPTION '재인계 후 옛 화면 재사용'; END IF;
END;
$$;
ROLLBACK;
