-- 격리 서버 전용. 실제 회원이나 AI 호출 없이 센터별 지표와 권한을 검증한다.
BEGIN;
DO $$
DECLARE
  home uuid := gen_random_uuid();
  away uuid := gen_random_uuid();
  manager uuid := gen_random_uuid();
  trainer uuid := gen_random_uuid();
  other uuid := gen_random_uuid();
  member uuid := gen_random_uuid();
  today date := (statement_timestamp() AT TIME ZONE 'Asia/Seoul')::date;
  record_id uuid;
  slot jsonb;
  report jsonb;
BEGIN
  IF has_function_privilege('anon','public.center_ai_usage(date)','execute')
    OR has_function_privilege('authenticated','public.reserve_center_ai_generation(text,uuid,uuid,text)','execute')
    OR NOT has_function_privilege('service_role','public.reserve_center_ai_generation(text,uuid,uuid,text)','execute')
    OR has_table_privilege('authenticated','private.center_ai_daily','select')
    OR has_table_privilege('authenticated','private.center_ai_daily','insert')
    OR NOT EXISTS (SELECT 1 FROM cron.job WHERE jobname='gyman-center-ai-daily-cleanup' AND active)
    THEN RAISE EXCEPTION '센터 집계 권한 또는 정리 예약 오류'; END IF;

  INSERT INTO auth.users(id) VALUES(manager),(trainer),(other);
  INSERT INTO public.centers(id,name) VALUES(home,'시범 센터'),(away,'다른 센터');
  INSERT INTO public.admin_profiles(user_id,center_id,name)
    VALUES(manager,home,'관리자'),(other,away,'외부 관리자');
  INSERT INTO public.trainer_profiles(user_id,center_id,name) VALUES(trainer,home,'수업 담당자');
  INSERT INTO public.member_profiles(id,center_id,name,created_by_trainer_id)
    VALUES(member,home,'가상 회원',trainer);

  -- 시범 시작일과 마지막 날을 포함하되 바로 앞뒤 기록과 다른 센터를 제외한다.
  UPDATE private.ai_budget SET tracking_started_on=today-35, blocked_until=NULL;
  INSERT INTO private.center_ai_daily(center_id,day,feature,calls)
    VALUES(home,today-21,'message',1),(home,today-20,'message',2),
          (home,today-14,'memo',3),(home,today-13,'memo',4),(away,today-20,'memo',99);
  PERFORM set_config('request.jwt.claim.sub',manager::text,true);
  report := public.center_ai_usage(today-20);
  IF jsonb_array_length(report->'rows')<>2 OR report#>>'{rows,0,calls}'<>'2'
      OR report#>>'{rows,1,calls}'<>'3' OR report->>'center_id'<>home::text
      OR report::text LIKE '%'||member::text||'%' OR report::text LIKE '%'||trainer::text||'%'
    THEN RAISE EXCEPTION '기간 또는 센터 분리 오류'; END IF;
  BEGIN
    PERFORM public.center_ai_usage(today-30);
    RAISE EXCEPTION '보유 기간 밖 조회가 허용됨';
  EXCEPTION WHEN SQLSTATE '22023' THEN NULL; END;
  BEGIN
    PERFORM public.center_ai_usage(today+1);
    RAISE EXCEPTION '미래 시작일이 허용됨';
  EXCEPTION WHEN SQLSTATE '22023' THEN NULL; END;
  PERFORM set_config('request.jwt.claim.sub',trainer::text,true);
  BEGIN
    PERFORM public.center_ai_usage();
    RAISE EXCEPTION '일반 트레이너가 센터 집계 조회';
  EXCEPTION WHEN SQLSTATE '42501' THEN NULL; END;

  TRUNCATE private.ai_attempts,private.ai_request_guard;
  -- 모델 통신 실패로 저장하지 못한 요청은 시도만 한 번 센다.
  slot := public.reserve_center_ai_generation(repeat('x',64),member,trainer,'memo');
  PERFORM public.finish_ai_generation((slot->>'lease')::uuid,NULL,NULL);
  -- 서비스 호출 없이 직접 넣은 메모와 기본 안내는 집계 대상이 아니다.
  INSERT INTO public.member_notes(member_id,trainer_id,content)
    VALUES(member,trainer,'직접 작성');
  UPDATE private.ai_budget SET blocked_until=clock_timestamp()+interval '1 minute';
  slot := public.reserve_center_ai_generation(repeat('y',64),member,trainer,'memo');
  IF slot->>'fallback' IS DISTINCT FROM 'temporary' THEN RAISE EXCEPTION '일시 제한 오류'; END IF;
  INSERT INTO public.member_notes(member_id,trainer_id,content,source,is_template)
    VALUES(member,trainer,'기본 메모','ai_draft',true) RETURNING id INTO record_id;
  PERFORM public.finish_ai_generation((slot->>'lease')::uuid,record_id,NULL);
  PERFORM public.finish_ai_generation((slot->>'lease')::uuid,record_id,NULL);
  UPDATE public.member_profiles SET deleted_at=now() WHERE id=member;
  PERFORM set_config('request.jwt.claim.sub',manager::text,true);
  report := public.center_ai_usage();
  IF jsonb_array_length(report->'rows')<>1 OR report#>>'{rows,0,calls}'<>'1'
     OR report#>>'{rows,0,generated}'<>'0' OR report#>>'{rows,0,temporary_fallback}'<>'1'
     OR report::text LIKE '%기본 메모%' THEN RAISE EXCEPTION '기본 문구 또는 중복 완료 처리 오류'; END IF;
  PERFORM set_config('request.jwt.claim.sub',other::text,true);
  IF public.center_ai_usage()->'rows'<>'[]'::jsonb THEN RAISE EXCEPTION '타 센터 실적 노출'; END IF;
END;
$$;
ROLLBACK;
