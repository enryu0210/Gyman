-- 격리 서버 전용. 실회원 자료와 분리된 시험 계정의 권한과 동의 경계를 확인한다.
BEGIN;
DO $$
DECLARE
  actor uuid := gen_random_uuid();
  login uuid := gen_random_uuid();
  member uuid := gen_random_uuid();
  center uuid := gen_random_uuid();
  count_before bigint;
BEGIN
  IF has_table_privilege('anon','center_ops.staff_access','SELECT')
    OR has_table_privilege('authenticated','center_ops.staff_access','INSERT,SELECT,DELETE,UPDATE,TRUNCATE')
    OR has_table_privilege('service_role','center_ops.staff_access','UPDATE,DELETE,TRUNCATE')
    OR has_function_privilege('anon','public.center_member_cards(uuid)','EXECUTE')
    OR NOT EXISTS (SELECT FROM pg_policies WHERE policyname='center_documents'
      AND schemaname='storage' AND tablename='objects' AND permissive='RESTRICTIVE')
    OR EXISTS (SELECT 1 FROM pg_tables t WHERE t.schemaname='public' AND t.tablename<>'user_consents'
      AND NOT EXISTS (SELECT FROM pg_policies p WHERE p.policyname='center_documents'
        AND p.schemaname=t.schemaname AND p.tablename=t.tablename AND p.permissive='RESTRICTIVE'))
    THEN RAISE EXCEPTION '업무 이력 권한 또는 문서 정책 누락'; END IF;

  INSERT INTO auth.users(id,email,email_confirmed_at) VALUES(actor,'coach@example.invalid',now());
  INSERT INTO auth.sessions(id,user_id) VALUES(login,actor);
  INSERT INTO public.centers(id,name) VALUES(center,'가상 센터');
  INSERT INTO public.trainer_profiles(user_id,center_id,name) VALUES(actor,center,'가상 트레이너');
  INSERT INTO public.member_profiles(id,center_id,name,created_by_trainer_id)
    VALUES(member,center,'시험 비공개 이름',actor);
  INSERT INTO public.user_consents(user_id,terms_version,privacy_version)
    VALUES(actor,'2026-12-17','2026-12-23.2');
  PERFORM set_config('request.jwt.claims',jsonb_build_object('session_id',login,'sub',actor)::text,true);
  PERFORM set_config('request.jwt.claim.sub',actor::text,true);
  PERFORM set_config('request.headers','{"x-gyman-client":"center-1","x-forwarded-for":"192.0.2.7","authorization":"저장 금지"}',true);
  PERFORM set_config('request.path','/member_profiles',true);
  PERFORM set_config('request.method','GET',true);
  EXECUTE 'SET LOCAL ROLE authenticated';
  IF EXISTS (SELECT FROM public.member_profiles WHERE id=member) THEN
    RAISE EXCEPTION '베타 동의만으로 조회됨'; END IF;
  BEGIN
    PERFORM center_ops.check_request();
    RAISE EXCEPTION '이전 동의로 업무 요청 허용';
  EXCEPTION WHEN SQLSTATE 'PT403' THEN NULL; END;
  BEGIN
    PERFORM public.accept_required_documents(actor,'2026-12-17','2026-12-23.2',true,true);
    RAISE EXCEPTION '이전 버전 재동의가 허용됨';
  EXCEPTION WHEN SQLSTATE 'PT409' THEN NULL; END;
  BEGIN
    PERFORM public.accept_required_documents(actor,'2026-12-17','2026-12-24.center.1',true,true);
    RAISE EXCEPTION '이전 센터 시험 문서가 허용됨';
  EXCEPTION WHEN SQLSTATE 'PT409' THEN NULL; END;
  PERFORM public.accept_required_documents(actor,'2026-12-17','2026-12-24.center.2',true,true);
  PERFORM center_ops.check_request();
  IF NOT EXISTS(SELECT FROM public.center_member_cards(member) WHERE id=member) THEN
    RAISE EXCEPTION '재동의 후 회원 열람 실패'; END IF;
  BEGIN
    PERFORM 1 FROM center_ops.staff_access;
    RAISE EXCEPTION '업무 계정의 이력 열람이 허용됨';
  EXCEPTION WHEN insufficient_privilege THEN NULL; END;
  PERFORM set_config('request.headers','{}',true);
  BEGIN
    PERFORM center_ops.check_request();
    RAISE EXCEPTION '구버전 업무 접근이 허용됨';
  EXCEPTION WHEN SQLSTATE 'PT426' THEN NULL; END;
  EXECUTE 'RESET ROLE';

  -- 로그인 화면의 상태와 무관하게 서버 세션을 종료한 뒤 권한이 남으면 중단한다.
  DELETE FROM auth.sessions WHERE id=login;
  EXECUTE 'SET LOCAL ROLE authenticated';
  IF center_ops.documents_ready() OR EXISTS(SELECT FROM public.user_consents WHERE user_id=actor)
     OR EXISTS(SELECT FROM public.member_profiles WHERE id=member)
    THEN RAISE EXCEPTION '로그아웃 이후 연결된 업무 자료가 남음'; END IF;
  BEGIN
    PERFORM center_ops.check_request();
    RAISE EXCEPTION '종료된 로그인 허용';
  EXCEPTION WHEN SQLSTATE 'PT401' THEN NULL; END;
  EXECUTE 'RESET ROLE';

  BEGIN
    UPDATE center_ops.staff_access SET resource='시험' WHERE actor_id=actor;
    RAISE EXCEPTION '접근 기록 덮어쓰기 허용';
  EXCEPTION WHEN insufficient_privilege THEN NULL; END;
  BEGIN
    DELETE FROM center_ops.staff_access WHERE actor_id=actor;
    RAISE EXCEPTION '접근 기록 삭제 허용';
  EXCEPTION WHEN insufficient_privilege THEN NULL; END;
  SELECT count(*) INTO count_before FROM center_ops.staff_access WHERE actor_id=actor;
  IF count_before<>1 OR NOT EXISTS (
    SELECT FROM center_ops.staff_access a WHERE actor_id=actor AND member_id=member AND center_id=center
      AND action='상세' AND source_ip='192.0.2.7' AND a::text NOT LIKE '%시험 비공개%'
      AND a::text NOT LIKE '%저장 금지%')
    THEN RAISE EXCEPTION '업무 접근 이력 오류'; END IF;
  BEGIN
    UPDATE public.member_profiles SET name='변경 취소' WHERE id=member;
    RAISE SQLSTATE 'PT409' USING MESSAGE='시험 변경 취소';
  EXCEPTION WHEN SQLSTATE 'PT409' THEN NULL; END;
  IF (SELECT count(*) FROM center_ops.staff_access WHERE actor_id=actor)<>count_before
    THEN RAISE EXCEPTION '저장 취소가 성공 이력으로 남음'; END IF;
END;
$$;
ROLLBACK;
