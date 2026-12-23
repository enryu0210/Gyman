-- 격리 DB에서만 실행한다. 같은 모델 요청이어도 회원별 초안과 호출 집계가 섞이지 않아야 한다.
BEGIN;
DO $$
DECLARE
  home uuid := gen_random_uuid();
  trainer uuid := gen_random_uuid();
  first_member uuid := gen_random_uuid();
  second_member uuid := gen_random_uuid();
  draft uuid;
  k text := repeat('a',64);
  slot jsonb;
  lease uuid;
  totals private.center_ai_daily%ROWTYPE;
BEGIN
  IF has_function_privilege('authenticated','public.reserve_draft_generation(text,uuid,uuid,text,text,boolean)','execute')
    OR has_function_privilege('anon','public.finish_draft_generation(uuid,uuid,text,text)','execute')
    OR has_table_privilege('authenticated','private.ai_phrases','select')
    OR has_table_privilege('anon','private.ai_phrases','insert')
    OR NOT EXISTS (SELECT 1 FROM cron.job WHERE jobname='gyman-ai-phrase-cleanup' AND active)
    THEN RAISE EXCEPTION '공통 문장 권한 또는 정리 예약 오류'; END IF;

  TRUNCATE private.ai_attempts,private.ai_request_guard,private.ai_phrases;
  UPDATE private.ai_budget SET blocked_until=NULL;
  INSERT INTO auth.users(id) VALUES(trainer);
  INSERT INTO public.centers(id,name) VALUES(home,'가상 센터');
  INSERT INTO public.trainer_profiles(user_id,center_id,name) VALUES(trainer,home,'담당자');
  INSERT INTO public.member_profiles(id,center_id,name,created_by_trainer_id)
    VALUES(first_member,home,'첫째',trainer),(second_member,home,'둘째',trainer);

  slot := public.reserve_draft_generation(repeat('1',64),first_member,trainer,'memo',k,false);
  lease := (slot->>'lease')::uuid;
  INSERT INTO public.member_notes(member_id,trainer_id,source,content)
    VALUES(first_member,trainer,'ai_draft','첫째의 개별 내용') RETURNING id INTO draft;
  PERFORM public.finish_draft_generation(lease,draft,NULL,'어떤 동작이 기억나나요?');
  PERFORM public.finish_draft_generation(lease,draft,NULL,'중복 완료');
  IF (SELECT phrase FROM private.ai_phrases WHERE phrase_key=k) IS DISTINCT FROM '어떤 동작이 기억나나요?'
    OR public.reserve_draft_generation(repeat('1',64),first_member,trainer,'memo',k,true)->>'state'<>'reuse'
    THEN RAISE EXCEPTION '검수 중인 초안 중복 또는 문장 변경'; END IF;

  slot := public.reserve_draft_generation(repeat('2',64),second_member,trainer,'memo',k,false);
  IF slot->>'phrase' IS DISTINCT FROM '어떤 동작이 기억나나요?' OR slot ? 'id'
    THEN RAISE EXCEPTION '다른 회원의 개인 초안 참조 또는 재사용 실패'; END IF;
  INSERT INTO public.member_notes(member_id,trainer_id,source,content)
    VALUES(second_member,trainer,'ai_draft','둘째의 개별 내용') RETURNING id INTO draft;
  PERFORM public.finish_draft_generation((slot->>'lease')::uuid,draft,NULL,NULL);
  UPDATE private.ai_phrases SET expires_at=now()-interval '1 second';
  slot := public.reserve_draft_generation(repeat('3',64),second_member,trainer,'memo',k,true);
  IF slot->>'fallback' IS DISTINCT FROM 'instant' OR slot->>'phrase' IS NOT NULL
    THEN RAISE EXCEPTION '기한이 지난 공통 문장 사용'; END IF;
  INSERT INTO public.member_notes(member_id,trainer_id,source,content,is_template)
    VALUES(second_member,trainer,'ai_draft','기본 문구',true) RETURNING id INTO draft;
  PERFORM public.finish_draft_generation((slot->>'lease')::uuid,draft,NULL,NULL);
  SELECT * INTO STRICT totals FROM private.center_ai_daily WHERE center_id=home;
  IF totals.generated<>2 OR totals.cached<>1 OR totals.instant<>1 OR totals.timed_drafts<>3
    OR totals.calls<>1 OR totals.provider_fallback<>0 OR (SELECT count(*) FROM private.ai_attempts)<>1
    THEN RAISE EXCEPTION '빠른 작성과 중복 처리 통계 오류'; END IF;
  slot := public.reserve_draft_generation(repeat('4',64),first_member,trainer,'memo',k,false);
  PERFORM public.finish_draft_generation((slot->>'lease')::uuid,NULL,NULL,'저장 실패');
  slot := public.reserve_draft_generation(repeat('5',64),first_member,trainer,'memo',k,false);
  PERFORM public.finish_draft_generation((slot->>'lease')::uuid,draft,NULL,'010-0000-0000 연락처');
  IF EXISTS(SELECT FROM private.ai_phrases WHERE expires_at>now())
    THEN RAISE EXCEPTION '저장 실패 또는 부적합한 문장 재사용'; END IF;
END;
$$;
ROLLBACK;
