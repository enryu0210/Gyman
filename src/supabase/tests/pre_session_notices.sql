-- 격리 프로젝트의 가상 센터에서만 실행한다. 다른 테스트의 예약과 겹치지 않도록 회원별로 대조한다.
BEGIN;
CREATE FUNCTION pg_temp.notice_revision(p_member uuid) RETURNS text LANGUAGE sql AS $$
  SELECT data->>'revision' FROM jsonb_array_elements(public.admin_handover_overview()->'members') data
    WHERE data->>'id'=p_member::text;
$$;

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
  night uuid := gen_random_uuid();
  sent uuid := gen_random_uuid();
  dismissed uuid := gen_random_uuid();
  first_draft uuid;
  second_draft uuid;
  other_draft uuid;
  sent_id uuid;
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
  -- 앱에서 입력한 시각 그대로 보관한다. 자정 직후와 늦은 밤 모두 같은 안내 대상 날짜다.
  INSERT INTO public.sessions(id,contract_id,scheduled_at,status) VALUES
    (morning,contract,day_start+interval '5 minutes','scheduled'),
    (night,contract,day_start+interval '23 hours','scheduled'),
    (sent,contract,day_start+interval '8 hours','scheduled'),
    (dismissed,contract,day_start+interval '10 hours','scheduled'),
    (gen_random_uuid(),contract,day_start-interval '3 hours','scheduled'),
    (gen_random_uuid(),contract,day_start+interval '26 hours','scheduled'),
    (gen_random_uuid(),contract,day_start+interval '12 hours','requested'),
    (gen_random_uuid(),contract,day_start+interval '14 hours','done');
  IF has_function_privilege('anon','public.enqueue_pre_session_notices()','execute')
    OR has_function_privilege('authenticated','public.enqueue_pre_session_notices()','execute')
    OR has_function_privilege('authenticated','private.enqueue_member_notices(uuid,boolean)','execute')
    OR has_function_privilege('anon','public.send_reviewed_notices(uuid[])','execute')
  THEN RAISE EXCEPTION '적재·발송 권한 범위 오류'; END IF;

  -- 실행 시각에 관계없이 수동 생성이 정기 작업에 선행한 경우를 재현한다.
  DELETE FROM public.outgoing_notifications WHERE target_member_id=member;
  SET LOCAL ROLE authenticated;
  PERFORM set_config('request.jwt.claim.sub',first_id::text,true);
  IF public.pre_session_candidate(member,night)->>'already_handled' IS DISTINCT FROM 'false'
    OR public.pre_session_candidate(member)->>'id' IS DISTINCT FROM morning::text
  THEN RAISE EXCEPTION '야간 또는 오전 수업 후보 오류'; END IF;
  -- AI를 먼저 사용해도 자동 안내가 같은 수업에 중복 생성되면 안 된다.
  INSERT INTO public.outgoing_notifications(trainer_id,target_member_id,source_session_id,trigger_type,
    content,ai_generated,ai_original_content,ai_prompt_snapshot,scheduled_for,source_scheduled_at)
    VALUES (first_id,member,morning,'pre_session','이전 개인 문구',true,'비공개 원문','이전 입력',now(),day_start+interval '5 minutes')
    RETURNING id INTO first_draft;
  BEGIN
    INSERT INTO public.outgoing_notifications(trainer_id,target_member_id,trigger_type,content,scheduled_for)
      VALUES (first_id,member,'pre_session','수업 누락',now());
    RAISE EXCEPTION '수업 없는 전날 안내 생성';
  EXCEPTION WHEN SQLSTATE 'PT409' THEN NULL; END;
  RESET ROLE;
  PERFORM public.enqueue_pre_session_notices();
  IF public.enqueue_pre_session_notices()<>0 OR
    (SELECT count(*) FROM public.outgoing_notifications WHERE target_member_id=member)<>4
    OR NOT EXISTS (SELECT 1 FROM public.outgoing_notifications WHERE source_session_id=night
      AND content LIKE '%23시 00분%' AND (scheduled_for AT TIME ZONE 'Asia/Seoul')::time=time '20:00')
  THEN RAISE EXCEPTION '정기 작업 반복 실행·시각 오류'; END IF;

  SET LOCAL ROLE authenticated;
  PERFORM set_config('request.jwt.claim.sub',first_id::text,true);
  UPDATE public.outgoing_notifications SET status='approved',approved_at=now() WHERE id=first_draft;
  UPDATE public.outgoing_notifications SET status='canceled' WHERE source_session_id=dismissed;
  UPDATE public.outgoing_notifications SET status='sent',approved_at=now(),sent_at=now()
    WHERE source_session_id=sent RETURNING id INTO STRICT sent_id;
  BEGIN
    UPDATE public.outgoing_notifications SET status='canceled',replaced_on_handover=true
      WHERE source_session_id=night;
    RAISE EXCEPTION '인계 사유 위조 허용';
  EXCEPTION WHEN insufficient_privilege THEN NULL; END;
  DELETE FROM public.outgoing_notifications WHERE id=sent_id;
  IF FOUND THEN RAISE EXCEPTION '발송한 안내 삭제 허용'; END IF;
  PERFORM set_config('request.jwt.claim.sub',admin_id::text,true);
  PERFORM public.handover_member(member,first_id,second_id,pg_temp.notice_revision(member));

  PERFORM set_config('request.jwt.claim.sub',first_id::text,true);
  UPDATE public.outgoing_notifications SET status='sent',sent_at=now() WHERE id=first_draft;
  IF FOUND OR public.pre_session_candidate(member,night) IS NOT NULL
  THEN RAISE EXCEPTION '인계 후 이전 담당자가 처리 가능'; END IF;
  PERFORM set_config('request.jwt.claim.sub',second_id::text,true);
  SELECT id INTO STRICT second_draft FROM public.outgoing_notifications WHERE source_session_id=morning;
  SELECT id INTO STRICT other_draft FROM public.outgoing_notifications WHERE source_session_id=night;
  IF first_draft=second_draft OR (SELECT count(*) FROM public.outgoing_notifications)<>2
    OR NOT EXISTS (SELECT 1 FROM public.outgoing_notifications WHERE id=second_draft
      AND content LIKE '%00시 05분%신규 트레이너 드림' AND status='draft' AND NOT ai_generated
      AND approved_at IS NULL AND sent_at IS NULL)
    OR public.pre_session_candidate(member,sent)->>'already_handled' IS DISTINCT FROM 'true'
    OR public.pre_session_candidate(member,dismissed)->>'already_handled' IS DISTINCT FROM 'true'
  THEN RAISE EXCEPTION '인계 후 새 초안 또는 비공개 범위 오류'; END IF;
  BEGIN
    PERFORM public.send_reviewed_notices(ARRAY[second_draft,first_draft]);
    RAISE EXCEPTION '오래된 일괄 발송 요청 성공';
  EXCEPTION WHEN SQLSTATE 'PT409' THEN NULL; END;
  IF NOT EXISTS (SELECT 1 FROM public.outgoing_notifications WHERE id=second_draft AND status='draft')
  THEN RAISE EXCEPTION '일부만 발송됨'; END IF;
  PERFORM public.send_reviewed_notices(ARRAY[other_draft]);
  BEGIN
    PERFORM public.send_reviewed_notices(ARRAY[other_draft]);
    RAISE EXCEPTION '중복 발송 허용';
  EXCEPTION WHEN SQLSTATE 'PT409' THEN NULL; END;

  PERFORM set_config('request.jwt.claim.sub',customer::text,true);
  -- 발송한 행을 읽을 수 있어도 생성 자료와 검수 전 문구에는 접근할 수 없어야 한다.
  IF has_column_privilege('public.outgoing_notifications', 'ai_prompt_snapshot', 'SELECT')
    OR has_column_privilege('public.outgoing_notifications', 'ai_original_content', 'SELECT')
  THEN RAISE EXCEPTION '회원의 AI 감사 열 접근 허용'; END IF;
  PERFORM public.mark_notice_read(sent_id);
  IF (SELECT count(*) FROM public.outgoing_notifications)<>2
    OR NOT EXISTS (SELECT 1 FROM public.outgoing_notifications WHERE id=sent_id AND read_at IS NOT NULL)
  THEN RAISE EXCEPTION '회원에게 노출되는 발송 내역 오류'; END IF;
  PERFORM set_config('request.jwt.claim.sub',admin_id::text,true);
  PERFORM public.handover_member(member,second_id,first_id,pg_temp.notice_revision(member));
  RESET ROLE;
  -- 감사 열은 로그인 역할에 비공개이므로 관리 권한에서만 실제 보존 상태를 확인한다.
  IF NOT EXISTS (SELECT 1 FROM public.outgoing_notifications WHERE id=second_draft
      AND ai_prompt_snapshot IS NULL AND ai_original_content IS NULL)
    OR public.enqueue_pre_session_notices()<>0
    OR (SELECT count(*) FROM public.outgoing_notifications WHERE target_member_id=member
      AND replaced_on_handover AND status='canceled')<>3
    OR (SELECT count(*) FROM public.outgoing_notifications WHERE target_member_id=member
      AND status='draft' AND trainer_id=first_id AND id<>first_draft)<>1
    OR (SELECT count(*) FROM public.outgoing_notifications WHERE target_member_id=member AND status='sent')<>2
    OR (SELECT count(*) FROM public.outgoing_notifications WHERE source_session_id=dismissed)<>1
  THEN RAISE EXCEPTION '재인계·중복·직접 취소 보존 오류'; END IF;
END;
$$;
ROLLBACK;
