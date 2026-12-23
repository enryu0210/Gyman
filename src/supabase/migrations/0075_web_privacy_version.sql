-- 같은 날 개정한 웹 처리방침은 새 동의가 필요하다. 기존 동의 기록과 선택 항목은 보존한다.
BEGIN;
SET LOCAL lock_timeout='5s';
CREATE OR REPLACE FUNCTION public.accept_required_documents(
  p_user uuid, p_terms text, p_privacy text, p_terms_accepted boolean, p_privacy_accepted boolean
) RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
BEGIN
  IF auth.uid() IS NULL OR auth.uid() IS DISTINCT FROM p_user THEN
    RAISE SQLSTATE '42501' USING MESSAGE='계정을 다시 확인해 주세요.';
  END IF;
  IF p_terms IS DISTINCT FROM '2026-12-17' OR p_privacy IS DISTINCT FROM '2026-12-23.2'
    OR p_terms_accepted IS NOT TRUE OR p_privacy_accepted IS NOT TRUE THEN
    RAISE SQLSTATE 'PT409' USING MESSAGE='최신 문서 두 건을 모두 확인해 주세요.';
  END IF;
  INSERT INTO public.user_consents AS current_doc(user_id,terms_version,privacy_version)
    VALUES(p_user,p_terms,p_privacy)
    ON CONFLICT(user_id) DO UPDATE SET terms_version=p_terms,privacy_version=p_privacy,agreed_at=clock_timestamp()
      WHERE (current_doc.terms_version,current_doc.privacy_version) IS DISTINCT FROM (p_terms,p_privacy);
END;
$$;
REVOKE ALL ON FUNCTION public.accept_required_documents(uuid,text,text,boolean,boolean) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.accept_required_documents(uuid,text,text,boolean,boolean) TO authenticated;
COMMIT;
