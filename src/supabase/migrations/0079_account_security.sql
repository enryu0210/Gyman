-- 관리자와 운영자는 로그인 방식에 관계없이 인증 앱 확인을 마쳐야 업무를 시작한다.
BEGIN;
SET LOCAL lock_timeout='5s';

CREATE OR REPLACE FUNCTION private.admin_needs_mfa() RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $$
  SELECT EXISTS(SELECT FROM public.admin_profiles a WHERE a.user_id=auth.uid() AND a.deleted_at IS NULL)
    AND NOT (
      coalesce(auth.jwt()->>'aal','')='aal2'
      AND EXISTS(SELECT FROM auth.sessions s WHERE s.user_id=auth.uid()
        AND s.id::text=auth.jwt()->>'session_id' AND s.aal::text='aal2')
      AND EXISTS(SELECT FROM auth.mfa_factors f WHERE f.user_id=auth.uid()
        AND f.status::text='verified' AND f.factor_type::text='totp')
    )
$$;
REVOKE ALL ON FUNCTION private.admin_needs_mfa() FROM PUBLIC,anon,authenticated;

-- 토큰에 적힌 수준과 실제 세션을 함께 확인한다. 저장소·실시간 구독도 같은 판정을 사용한다.
CREATE OR REPLACE FUNCTION private.business_session() RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $$
  SELECT private.session_active() AND NOT private.admin_needs_mfa()
$$;
REVOKE ALL ON FUNCTION private.business_session() FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION private.business_session() TO authenticated;

-- 로그인 직후에 업무 자료를 가져오지 않고도 필요한 절차만 안내할 수 있다.
CREATE OR REPLACE FUNCTION public.account_security_status() RETURNS text
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $$
BEGIN
  IF NOT private.session_active() THEN RAISE SQLSTATE 'PT401' USING MESSAGE='다시 로그인해 주세요.'; END IF;
  IF NOT private.admin_needs_mfa() THEN RETURN 'ready'; END IF;
  IF EXISTS(SELECT FROM auth.mfa_factors WHERE user_id=auth.uid()
    AND factor_type::text='totp' AND status::text='verified') THEN RETURN 'challenge'; END IF;
  RETURN 'enroll';
END;
$$;

-- 문서 재확인은 로그인만으로 허용한다. 담당 업무와 설정 변경에는 2단계 인증을 요구한다.
CREATE OR REPLACE FUNCTION gyman_guard.check_session() RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
BEGIN
  IF current_setting('role',true)<>'authenticated' THEN RETURN; END IF;
  IF NOT private.session_active() THEN RAISE SQLSTATE 'PT401' USING MESSAGE='다시 로그인해 주세요.'; END IF;
  IF coalesce(current_setting('request.path',true),'') NOT IN
    ('/rpc/account_security_status','/user_consents','/rpc/accept_required_documents')
    AND private.admin_needs_mfa() THEN
    RAISE SQLSTATE 'PT403' USING MESSAGE='인증 앱에서 2단계 인증을 마쳐 주세요.';
  END IF;
END;
$$;

DO $$
DECLARE target regclass;
BEGIN
  FOR target IN SELECT c.oid::regclass FROM pg_class c
    WHERE c.relkind='r' AND c.relrowsecurity AND
      ((c.relnamespace='public'::regnamespace AND c.relname<>'user_consents') OR c.oid='storage.objects'::regclass)
  LOOP
    EXECUTE format('DROP POLICY IF EXISTS gyman_verified_session ON %s',target);
    EXECUTE format('CREATE POLICY gyman_verified_session ON %s AS RESTRICTIVE TO authenticated
      USING ((SELECT private.business_session())) WITH CHECK ((SELECT private.business_session()))',target);
  END LOOP;
END;
$$;

-- 화면에는 브라우저·운영체제 종류만 전달한다. 세션의 원문 주소, 토큰과 기기 정보는 응답에서 제외한다.
CREATE OR REPLACE FUNCTION private.device_title(agent text) RETURNS text
LANGUAGE sql IMMUTABLE SET search_path='' AS $$
  SELECT (CASE WHEN agent ILIKE '%Edg/%' THEN 'Edge'
               WHEN agent ILIKE '%Firefox/%' THEN 'Firefox'
               WHEN agent ILIKE '%Chrome/%' OR agent ILIKE '%CriOS/%' THEN 'Chrome'
               WHEN agent ILIKE '%Safari/%' THEN 'Safari' ELSE '앱 또는 브라우저' END)
    || ' · ' ||
    (CASE WHEN agent ILIKE '%Android%' THEN 'Android'
          WHEN agent ILIKE '%iPhone%' OR agent ILIKE '%iPad%' THEN 'iOS'
          WHEN agent ILIKE '%Windows%' THEN 'Windows'
          WHEN agent ILIKE '%Macintosh%' THEN 'macOS'
          WHEN agent ILIKE '%Linux%' THEN 'Linux' ELSE '기기 미확인' END)
$$;
REVOKE ALL ON FUNCTION private.device_title(text) FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.my_login_devices() RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $$
BEGIN
  IF NOT private.business_session() THEN RAISE insufficient_privilege; END IF;
  RETURN coalesce((
    SELECT jsonb_agg(jsonb_build_object(
      'id',s.id,'device',private.device_title(s.user_agent),
      'current',s.id::text=auth.jwt()->>'session_id','started',s.created_at,
      'recent',coalesce(s.refreshed_at,s.updated_at,s.created_at),'verified',s.aal::text='aal2'
    ) ORDER BY (s.id::text=auth.jwt()->>'session_id') DESC,s.created_at DESC)
    FROM auth.sessions s WHERE s.user_id=auth.uid() AND (s.not_after IS NULL OR s.not_after>now())
  ),'[]'::jsonb);
END;
$$;

-- 반드시 자기 계정의 다른 세션만 대상으로 삼는다. 현재 탭은 일반 로그아웃 절차를 사용한다.
CREATE OR REPLACE FUNCTION public.end_other_login(p_session uuid) RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
BEGIN
  IF NOT private.business_session() THEN RAISE insufficient_privilege; END IF;
  DELETE FROM auth.sessions WHERE user_id=auth.uid() AND id=p_session
    AND id::text<>auth.jwt()->>'session_id';
  RETURN FOUND;
END;
$$;
REVOKE ALL ON FUNCTION public.account_security_status(), public.my_login_devices(),
  public.end_other_login(uuid) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.account_security_status(), public.my_login_devices(),
  public.end_other_login(uuid) TO authenticated;
NOTIFY pgrst,'reload schema';
COMMIT;
