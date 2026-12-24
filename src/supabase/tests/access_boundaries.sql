-- 가상 자료 전용 회귀 시험. 서버의 역할별 허용 범위를 명시하고 모든 변경은 되돌린다.
BEGIN;
DO $$
DECLARE
  studio uuid := gen_random_uuid();
  coach uuid := gen_random_uuid();
  manager uuid := gen_random_uuid();
  member uuid := gen_random_uuid();
  recipient uuid := gen_random_uuid();
  alternate uuid := gen_random_uuid();
  address text := 'entry@example.invalid';
  secret text;
  next_secret text;
  login uuid := gen_random_uuid();
BEGIN
  IF EXISTS (
    SELECT FROM pg_tables t WHERE t.schemaname='public'
      AND (NOT t.rowsecurity OR has_table_privilege('anon',format('%I.%I',t.schemaname,t.tablename),
        'SELECT,INSERT,UPDATE,DELETE,TRUNCATE')
        OR has_table_privilege('authenticated',format('%I.%I',t.schemaname,t.tablename),
          'TRUNCATE,TRIGGER,REFERENCES'))
  ) OR EXISTS(
    SELECT FROM pg_class c WHERE c.relnamespace='public'::regnamespace AND c.relkind='v'
      AND (NOT coalesce('security_invoker=true'=ANY(c.reloptions),false)
        OR has_table_privilege('anon',c.oid,'SELECT'))
  ) OR EXISTS (
    SELECT FROM pg_proc p WHERE p.pronamespace='public'::regnamespace
      AND p.proowner=(SELECT oid FROM pg_roles WHERE rolname=current_user)
      AND NOT EXISTS(SELECT FROM pg_depend d WHERE d.classid='pg_proc'::regclass AND d.objid=p.oid AND d.deptype='e')
      AND has_function_privilege('anon',p.oid,'EXECUTE')
      AND p.oid NOT IN ('public.preview_center_admin_invite(text,text)'::regprocedure,
        'public.preview_center_trainer_invite(text,text)'::regprocedure,
        'public.verify_invite_code(text,text)'::regprocedure)
  ) OR has_schema_privilege('authenticated','public','CREATE')
    OR has_any_column_privilege('authenticated','public.admin_profiles','INSERT,UPDATE')
    OR has_column_privilege('authenticated','public.trainer_profiles','center_id','UPDATE')
    OR has_column_privilege('authenticated','public.member_profiles','assigned_trainer_id','UPDATE')
    OR has_table_privilege('authenticated','private.member_invitations','SELECT,INSERT,UPDATE,DELETE')
    OR has_function_privilege('authenticated','public.enqueue_pre_session_notices()','EXECUTE')
    THEN RAISE EXCEPTION '앱의 기본 권한 범위 확인 필요'; END IF;

  INSERT INTO auth.users(id,email,email_confirmed_at) VALUES
    (coach,'coach@example.invalid',now()),(manager,'admin@example.invalid',now()),
    (recipient,address,NULL),(alternate,'other@example.invalid',now());
  INSERT INTO public.centers(id,name) VALUES(studio,'가상 센터');
  INSERT INTO public.trainer_profiles(user_id,center_id,name) VALUES(coach,studio,'담당');
  INSERT INTO public.admin_profiles(user_id,center_id,name) VALUES(manager,studio,'센터장');
  INSERT INTO public.member_profiles(id,center_id,name,created_by_trainer_id,offline_consent_confirmed_at)
    VALUES(member,studio,'가상 회원',coach,now());
  INSERT INTO auth.sessions(id,user_id) VALUES(login,manager);
  PERFORM set_config('request.jwt.claims',jsonb_build_object('session_id',login)::text,true);
  PERFORM set_config('request.jwt.claim.sub',manager::text,true);
  IF NOT private.session_active() THEN RAISE EXCEPTION '유효한 세션 확인 실패'; END IF;
  SET LOCAL ROLE authenticated;
  PERFORM gyman_guard.check_session();
  IF public.current_admin_center_id() IS DISTINCT FROM studio THEN
    RAISE EXCEPTION '정상 관리자 세션 확인 실패'; END IF;
  BEGIN
    PERFORM public.issue_member_invite(member,address);
    RAISE EXCEPTION '센터 열람 권한만으로 회원 초대 허용';
  EXCEPTION WHEN insufficient_privilege THEN NULL; END;
  PERFORM set_config('request.jwt.claim.sub',coach::text,true);
  RESET ROLE;
  IF private.session_active() THEN RAISE EXCEPTION '계정이 다른 세션 허용'; END IF;
  SET LOCAL ROLE authenticated;
  secret := public.issue_member_invite(member,address);
  IF NOT public.verify_invite_code(secret,address) OR public.verify_invite_code(secret,'other@example.invalid')
    THEN RAISE EXCEPTION '초대 수신자 대조 오류'; END IF;
  PERFORM public.cancel_member_invite(member);
  IF public.verify_invite_code(secret,address) THEN RAISE EXCEPTION '취소된 초대 허용'; END IF;
  secret := public.issue_member_invite(member,address);
  next_secret := public.issue_member_invite(member,upper(address));
  IF public.verify_invite_code(secret,address) THEN RAISE EXCEPTION '재발급 전 초대 허용'; END IF;
  PERFORM set_config('request.jwt.claim.sub',alternate::text,true);
  IF public.claim_member_profile(next_secret) IS NOT NULL THEN RAISE EXCEPTION '수신자 불일치'; END IF;
  PERFORM set_config('request.jwt.claim.sub',recipient::text,true);
  IF public.claim_member_profile(next_secret) IS NOT NULL THEN RAISE EXCEPTION '이메일 미인증 허용'; END IF;
  RESET ROLE;
  UPDATE auth.users SET email_confirmed_at=now() WHERE id=recipient;
  UPDATE private.member_invitations SET expires_at=now()-interval '1 minute' WHERE member_id=member;
  UPDATE auth.sessions SET not_after=now()-interval '1 minute' WHERE id=login;
  SET LOCAL ROLE authenticated;
  IF public.claim_member_profile(next_secret) IS NOT NULL THEN RAISE EXCEPTION '만료 회원 초대 허용'; END IF;
  PERFORM set_config('request.jwt.claim.sub',manager::text,true);
  RESET ROLE;
  IF private.session_active() THEN RAISE EXCEPTION '만료 세션 허용'; END IF;
  SET LOCAL ROLE authenticated;
  BEGIN
    PERFORM gyman_guard.check_session();
    RAISE EXCEPTION '만료 관리 세션으로 업무 진행';
  EXCEPTION WHEN SQLSTATE 'PT401' THEN NULL; END;
  PERFORM set_config('request.jwt.claim.sub',coach::text,true);
  secret := public.issue_member_invite(member,address);
  PERFORM set_config('request.jwt.claim.sub',recipient::text,true);
  IF public.claim_member_profile(secret) IS DISTINCT FROM member OR public.claim_member_profile(secret) IS NOT NULL
    OR public.verify_invite_code(secret,address) THEN RAISE EXCEPTION '1회 한정 초대 확인 실패'; END IF;
  RESET ROLE;
  IF EXISTS(SELECT FROM private.member_invitations WHERE member_id=member) THEN
    RAISE EXCEPTION '사용한 초대 비교값 미정리'; END IF;
  UPDATE public.admin_profiles SET deleted_at=now() WHERE user_id=manager;
  PERFORM set_config('request.jwt.claim.sub',manager::text,true);
  SET LOCAL ROLE authenticated;
  IF public.current_admin_center_id() IS NOT NULL THEN RAISE EXCEPTION '회수된 관리자 범위 유지'; END IF;
END;
$$;
ROLLBACK;
