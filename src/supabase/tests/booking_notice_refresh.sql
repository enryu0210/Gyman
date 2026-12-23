-- 오전 9시 이후 확정과 9시 전 수동 초안 교체를 모두 검사한다.
BEGIN;
DO $$
DECLARE
  home uuid := gen_random_uuid();
  admin_id uuid := gen_random_uuid();
  first_id uuid := gen_random_uuid();
  second_id uuid := gen_random_uuid();
  customer uuid := gen_random_uuid();
  member uuid := gen_random_uuid();
  contract uuid := gen_random_uuid();
  morning uuid := gen_random_uuid();
  original uuid;
  replacement uuid;
  day_start timestamptz := (((now() AT TIME ZONE 'Asia/Seoul')::date + 1)::timestamp AT TIME ZONE 'UTC');
BEGIN
  INSERT INTO auth.users(id) VALUES (admin_id),(first_id),(second_id),(customer);
  INSERT INTO public.centers(id,name) VALUES (home,'안내 센터');
  INSERT INTO public.admin_profiles(user_id,center_id,name) VALUES (admin_id,home,'관리자');
  INSERT INTO public.trainer_profiles(user_id,center_id,name)
    VALUES (first_id,home,'이전'),(second_id,home,'신규');
  INSERT INTO public.member_profiles(id,user_id,center_id,name,created_by_trainer_id)
    VALUES (member,customer,home,'테스트회원',first_id);
  INSERT INTO public.pt_contracts(id,member_id,trainer_id,total_sessions,start_date)
    VALUES (contract,member,first_id,20,current_date);
  INSERT INTO public.trainer_working_hours(trainer_id,weekday,start_minute,end_minute)
    VALUES(first_id,extract(isodow FROM day_start AT TIME ZONE 'UTC'),540,1080);
  INSERT INTO public.sessions(id,contract_id,scheduled_at,status)
    VALUES(morning,contract,day_start+interval '14 hours','requested');
  IF EXISTS (SELECT 1 FROM public.outgoing_notifications WHERE source_session_id=morning)
    THEN RAISE EXCEPTION '확정 전 안내 생성'; END IF;
  UPDATE public.sessions SET status='scheduled' WHERE id=morning;
  IF EXISTS (SELECT 1 FROM public.outgoing_notifications WHERE source_session_id=morning)
     IS DISTINCT FROM ((now() AT TIME ZONE 'Asia/Seoul')::time>=time '09:00')
    THEN RAISE EXCEPTION '오전 9시 기준 불일치'; END IF;
  PERFORM private.enqueue_member_notices(member,false);
  UPDATE public.outgoing_notifications SET status='approved',approved_at=now()
    WHERE source_session_id=morning RETURNING id INTO STRICT original;
  UPDATE public.sessions SET scheduled_at=day_start+interval '16 hours' WHERE id=morning;
  SELECT id INTO STRICT replacement FROM public.outgoing_notifications
    WHERE source_session_id=morning AND status='draft' AND content LIKE '%16시 00분%' AND approved_at IS NULL;
  IF replacement=original OR NOT EXISTS (SELECT 1 FROM public.outgoing_notifications
      WHERE id=original AND replaced_on_handover AND status='canceled')
    THEN RAISE EXCEPTION '이전 승인 유지'; END IF;
  UPDATE public.sessions SET scheduled_at=scheduled_at WHERE id=morning;
  UPDATE public.outgoing_notifications SET status='canceled' WHERE id=replacement;
  UPDATE public.sessions SET scheduled_at=day_start+interval '17 hours' WHERE id=morning;
  IF EXISTS(SELECT 1 FROM public.outgoing_notifications WHERE source_session_id=morning AND status<>'canceled')
    THEN RAISE EXCEPTION '직접 취소 후 재생성'; END IF;
  -- 모델 응답 전에 예약이 변경되면 이전 시각으로 저장할 수 없다.
  DELETE FROM public.outgoing_notifications WHERE source_session_id=morning;
  BEGIN
    INSERT INTO public.outgoing_notifications(trainer_id,target_member_id,source_session_id,trigger_type,
       ai_generated,source_scheduled_at,content,scheduled_for)
    VALUES(first_id,member,morning,'pre_session',true,day_start+interval '16 hours','이전 시각',now());
    RAISE EXCEPTION '오래된 모델 응답 저장 성공';
  EXCEPTION WHEN SQLSTATE 'PT409' THEN NULL; END;
  BEGIN
    INSERT INTO public.outgoing_notifications(trainer_id,target_member_id,source_session_id,trigger_type,
       ai_generated,source_scheduled_at,content,scheduled_for)
    VALUES(first_id,member,morning,'pre_session',false,day_start+interval '16 hours','이전 시각',now());
    RAISE EXCEPTION '오래된 기본 문구 저장 성공';
  EXCEPTION WHEN SQLSTATE 'PT409' THEN NULL; END;
  PERFORM private.enqueue_member_notices(member,false);
  UPDATE public.sessions SET scheduled_at=day_start+interval '40 hours' WHERE id=morning;
  IF EXISTS(SELECT 1 FROM public.outgoing_notifications WHERE source_session_id=morning AND status='draft')
    THEN RAISE EXCEPTION '다른 날짜로 이동 후 초안 잔존'; END IF;
  UPDATE public.sessions SET scheduled_at=day_start+interval '14 hours' WHERE id=morning;
  UPDATE public.outgoing_notifications SET status='sent',sent_at=now(),approved_at=now()
    WHERE source_session_id=morning AND status='draft' RETURNING id INTO STRICT replacement;
  UPDATE public.sessions SET scheduled_at=day_start+interval '15 hours' WHERE id=morning;
  IF EXISTS(SELECT 1 FROM public.outgoing_notifications WHERE source_session_id=morning AND status='draft')
    THEN RAISE EXCEPTION '발송한 안내 재생성'; END IF;
END;
$$;
ROLLBACK;
