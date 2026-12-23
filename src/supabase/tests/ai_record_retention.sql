-- 격리 DB에서만 실행한다. 파기 경계, 다른 회원 보존, 탈퇴 중 늦은 기록을 확인한 뒤 되돌린다.
BEGIN;
DO $$
DECLARE
  coach uuid := gen_random_uuid();
  customer uuid := gen_random_uuid();
  member uuid := gen_random_uuid();
  another uuid := gen_random_uuid();
  boundary timestamptz := statement_timestamp() - interval '720 hours';
  saved_at timestamptz := now() - interval '1 day';
  notice_id uuid;
  row_time timestamptz;
BEGIN
  IF has_function_privilege('anon','private.purge_expired_ai_records()','execute')
    OR has_function_privilege('authenticated','private.purge_expired_ai_records()','execute')
    OR has_table_privilege('authenticated','public.ai_call_logs','update')
    OR (SELECT count(*) FROM cron.job WHERE jobname='purge-expired-ai-records'
        AND active AND schedule='*/5 * * * *' AND command='SELECT private.purge_expired_ai_records();')<>1
    THEN RAISE EXCEPTION '파기 권한 또는 예약 오류'; END IF;

  INSERT INTO auth.users(id) VALUES(coach),(customer);
  INSERT INTO public.trainer_profiles(user_id,name) VALUES(coach,'담당');
  INSERT INTO public.member_profiles(id,user_id,name,created_by_trainer_id)
    VALUES(member,customer,'회원',coach),(another,NULL,'다른 회원',coach);
  INSERT INTO public.pt_contracts(member_id,trainer_id,total_sessions,start_date)
    VALUES(member,coach,5,current_date);
  INSERT INTO public.member_notes(member_id,trainer_id,content) VALUES(member,coach,'보존할 메모');

  -- 같은 SQL 문 안에서 자정과 무관하게 직전·정각·직후를 비교한다.
  FOREACH row_time IN ARRAY ARRAY[boundary-interval '1 second', boundary, boundary+interval '1 second']
  LOOP
    INSERT INTO public.outgoing_notifications(trainer_id,target_member_id,trigger_type,content,
      status,ai_generated,ai_prompt_snapshot,ai_original_content,created_at,updated_at,scheduled_for,
      approved_at,sent_at,read_at)
      VALUES(coach,member,'manual','검수 본문','sent',true,'구버전 입력','원본',row_time,
        saved_at,row_time,saved_at,saved_at,saved_at) RETURNING id INTO notice_id;
    INSERT INTO public.ai_call_logs(trainer_id,member_id,function_name,status,created_at)
      VALUES(coach,member,'generate-message-draft','success',row_time);
  END LOOP;
  INSERT INTO public.outgoing_notifications(trainer_id,target_member_id,trigger_type,content,
    ai_generated,ai_original_content,scheduled_for) VALUES(coach,another,'manual','다른 본문',true,'최근 원본',now());
  INSERT INTO public.ai_call_logs(trainer_id,member_id,function_name,status,error)
    VALUES(coach,another,'generate-message-draft','failed','실패 응답 속 입력 본문');

  UPDATE public.outgoing_notifications SET ai_prompt_snapshot='재시도한 입력' WHERE id=notice_id;
  IF EXISTS (SELECT 1 FROM public.outgoing_notifications WHERE trainer_id=coach AND ai_prompt_snapshot IS NOT NULL)
    THEN RAISE EXCEPTION '입력 원문 저장 허용'; END IF;
  BEGIN
    UPDATE public.outgoing_notifications SET created_at=now() WHERE id=notice_id;
    RAISE EXCEPTION '생성 시각 변경으로 파기 연장 가능';
  EXCEPTION WHEN insufficient_privilege THEN NULL; END;
  PERFORM private.purge_expired_ai_records();
  PERFORM private.purge_expired_ai_records();
  IF (SELECT count(*) FROM public.outgoing_notifications WHERE target_member_id=member
        AND status='sent' AND content='검수 본문' AND updated_at=saved_at
        AND approved_at=saved_at AND sent_at=saved_at AND read_at=saved_at)<>3
    OR (SELECT count(ai_original_content) FROM public.outgoing_notifications WHERE target_member_id=member)<>1
    OR NOT EXISTS (SELECT 1 FROM public.outgoing_notifications WHERE id=notice_id AND ai_original_content='원본')
    OR (SELECT count(*) FROM public.ai_call_logs WHERE member_id=member)<>1
    OR EXISTS (SELECT 1 FROM public.ai_call_logs WHERE member_id=member AND created_at<=boundary)
    THEN RAISE EXCEPTION '30일 경계 또는 검수 기록 보존 오류'; END IF;

  PERFORM public.prepare_member_deletion(customer,'가상 탈퇴',NULL);
  -- 탈퇴 직전 시작한 생성이 늦게 끝나더라도 원본과 로그를 다시 남기지 않는다.
  INSERT INTO public.ai_call_logs(trainer_id,member_id,function_name,status)
    VALUES(coach,member,'generate-message-draft','success');
  BEGIN
    INSERT INTO public.outgoing_notifications(trainer_id,target_member_id,trigger_type,content,
      ai_generated,ai_original_content,scheduled_for) VALUES(coach,member,'manual','지연',true,'지연',now());
    RAISE EXCEPTION '탈퇴한 회원의 초안 생성 허용';
  EXCEPTION WHEN SQLSTATE 'PT409' THEN NULL; END;
  IF EXISTS (SELECT 1 FROM public.ai_call_logs WHERE member_id=member)
    OR EXISTS (SELECT 1 FROM public.outgoing_notifications WHERE target_member_id=member AND ai_original_content IS NOT NULL)
    OR (SELECT count(*) FROM public.outgoing_notifications WHERE target_member_id=member AND content='검수 본문')<>3
    OR NOT EXISTS (SELECT 1 FROM public.member_notes WHERE member_id=member AND content='보존할 메모')
    OR NOT EXISTS (SELECT 1 FROM public.outgoing_notifications WHERE target_member_id=another AND ai_original_content='최근 원본')
    OR NOT EXISTS (SELECT 1 FROM public.ai_call_logs WHERE member_id=another AND error='unclassified_error')
    THEN RAISE EXCEPTION '탈퇴 시 파기 및 다른 회원 보존 오류'; END IF;
END;
$$;
ROLLBACK;
