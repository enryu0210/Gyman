-- 격리 리허설 전용. 임계값 직전과 도달 시점을 나누고 모든 가상 이력을 되돌린다.
BEGIN;
DO $$
DECLARE
  actor uuid:=gen_random_uuid();
  other_actor uuid:=gen_random_uuid();
  studio uuid:=gen_random_uuid();
  login uuid:=gen_random_uuid();
  other_login uuid:=gen_random_uuid();
  alert uuid;
  sample uuid:=gen_random_uuid();
BEGIN
  IF has_function_privilege('authenticated','center_ops.export_access(timestamptz)','EXECUTE')
    OR has_function_privilege('anon','public.my_login_devices()','EXECUTE')
    OR has_table_privilege('authenticated','private.security_alerts','SELECT,UPDATE,DELETE,INSERT')
    OR has_table_privilege('service_role','private.login_observations','SELECT,UPDATE,DELETE,INSERT')
    THEN RAISE EXCEPTION '감지 자료·보관 원본 권한 확인 필요'; END IF;
  INSERT INTO auth.users(id,email,email_confirmed_at)
    VALUES(actor,'test-activity@example.invalid',now()),(other_actor,'test-other@example.invalid',now());
  INSERT INTO public.centers(id,name) VALUES(studio,'가상 센터');
  INSERT INTO public.trainer_profiles(user_id,center_id,name) VALUES(actor,studio,'가상 트레이너');
  INSERT INTO auth.sessions(id,user_id,user_agent,ip,created_at,updated_at,aal)
    VALUES(login,actor,'Windows Chrome/1','192.0.2.1',now(),now(),'aal1'),
          (other_login,other_actor,'Windows Chrome/1','192.0.2.1',now(),now(),'aal1');
  INSERT INTO auth.sessions(id,user_id,user_agent,ip,created_at,updated_at,aal)
    SELECT gen_random_uuid(),actor,'Windows Chrome/2','192.0.2.1'::inet,now(),now(),'aal1'
      FROM generate_series(1,3);
  INSERT INTO center_ops.staff_access(actor_id,center_id,action,resource,member_id)
    SELECT actor,studio,'목록','members',gen_random_uuid() FROM generate_series(1,48);
  INSERT INTO center_ops.staff_access(actor_id,center_id,action,resource,member_id)
    VALUES(actor,studio,'목록','members',sample),(actor,studio,'상세','members',sample);
  INSERT INTO center_ops.staff_access(actor_id,center_id,action,resource)
    SELECT actor,studio,'파일 링크','photos' FROM generate_series(1,19)
    UNION ALL SELECT actor,studio,'내보내기 요청','reports' FROM generate_series(1,2);
  IF EXISTS(SELECT FROM private.security_alerts WHERE actor_id=actor) THEN
    RAISE EXCEPTION '임계값 이전 경보 또는 중복 회원 계산'; END IF;
  INSERT INTO auth.sessions(id,user_id,user_agent,ip,created_at,updated_at,aal)
    SELECT gen_random_uuid(),actor,'Linux Firefox/1','192.0.2.2'::inet,now(),now(),'aal1'
      FROM generate_series(1,2);
  INSERT INTO center_ops.staff_access(actor_id,center_id,action,resource,member_id)
    VALUES(actor,studio,'상세','members',gen_random_uuid());
  INSERT INTO center_ops.staff_access(actor_id,center_id,action,resource)
    VALUES(actor,studio,'파일 링크','photos'),(actor,studio,'내보내기 요청','reports'),
          (actor,studio,'내보내기 요청','reports');
  IF (SELECT count(*) FROM private.security_alerts WHERE actor_id=actor)<>5 OR
    (SELECT count(DISTINCT kind) FROM private.security_alerts WHERE actor_id=actor)<>5 THEN
    RAISE EXCEPTION '이상 징후 감지 또는 중복 방지 확인 필요'; END IF;
  SELECT id INTO STRICT alert FROM private.security_alerts WHERE actor_id=actor AND kind='bulk_read' AND quantity=50;
  PERFORM set_config('request.jwt.claims',jsonb_build_object('session_id',other_login,'sub',other_actor)::text,true);
  PERFORM set_config('request.jwt.claim.sub',other_actor::text,true);
  EXECUTE 'SET LOCAL ROLE authenticated';
  IF public.security_alert_inbox()<>'[]'::jsonb OR public.review_security_alert(alert)
    OR public.end_other_login(login) THEN RAISE EXCEPTION '타 계정의 기기·경보 접근 허용'; END IF;
  EXECUTE 'RESET ROLE';
  -- 업무 알림과 개인 로그인 알림의 범위가 섞이지 않는지 권한 판정도 따로 검증한다.
  INSERT INTO public.admin_profiles(user_id,center_id,name) VALUES(other_actor,studio,'가상 센터장');
  IF private.can_review_alert(actor,studio) IS NOT TRUE OR private.can_review_alert(actor,NULL) IS TRUE
     OR private.can_review_alert(actor,gen_random_uuid()) IS TRUE THEN
    RAISE EXCEPTION '센터 관리자의 경보 범위 확인 필요'; END IF;
  UPDATE public.admin_profiles SET center_id=NULL,is_service_operator=true WHERE user_id=other_actor;
  IF private.can_review_alert(actor,NULL) IS NOT TRUE OR private.can_review_alert(actor,studio) IS NOT TRUE
    THEN RAISE EXCEPTION '운영자의 경보 범위 확인 필요'; END IF;
  PERFORM set_config('request.jwt.claims',jsonb_build_object('session_id',login,'sub',actor,'aal','aal1')::text,true);
  PERFORM set_config('request.jwt.claim.sub',actor::text,true);
  EXECUTE 'SET LOCAL ROLE authenticated';
  IF jsonb_array_length(public.security_alert_inbox())<>5 THEN RAISE EXCEPTION '경보 목록 확인 필요'; END IF;
  IF NOT public.review_security_alert(alert) THEN RAISE EXCEPTION '경보 확인 실패'; END IF;
  IF public.review_security_alert(alert) OR NOT public.security_alert_inbox() @> '[{"reviewed":true}]'::jsonb
    THEN RAISE EXCEPTION '본인 확인 처리 실패'; END IF;
  EXECUTE 'RESET ROLE';
  INSERT INTO public.admin_profiles(user_id,center_id,name) VALUES(actor,studio,'겸직 관리자');
  INSERT INTO public.user_consents(user_id,terms_version,privacy_version)
    VALUES(actor,'2026-12-17','2026-12-24.center.3');
  PERFORM set_config('request.headers','{"x-gyman-client":"center-1"}',true);
  PERFORM set_config('request.path','/admin_profiles',true);
  EXECUTE 'SET LOCAL ROLE authenticated';
  IF public.account_security_status()<>'enroll'
     OR EXISTS(SELECT FROM public.admin_profiles WHERE user_id=actor) THEN
    RAISE EXCEPTION '승격 후 미인증 관리 권한 확인 필요'; END IF;
  BEGIN
    PERFORM center_ops.check_request();
    RAISE EXCEPTION '미인증 세션의 업무 접근 허용';
  EXCEPTION WHEN SQLSTATE 'PT403' THEN NULL; END;
  EXECUTE 'RESET ROLE';
  -- 인증 계정을 삭제할 때 단기 비교값과 알림 및 그 확인 상태도 함께 정리해야 한다.
  DELETE FROM auth.users WHERE id=actor;
  IF EXISTS(SELECT FROM private.login_observations WHERE actor_id=actor)
    OR EXISTS(SELECT FROM private.security_alerts WHERE actor_id=actor)
    OR EXISTS(SELECT FROM private.security_reviews WHERE alert_id=alert)
    THEN RAISE EXCEPTION '계정 삭제 후 단기 보안 기록 잔존'; END IF;
END;
$$;
ROLLBACK;
