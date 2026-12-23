-- 필수 문서만 갱신한다. 선택 동의와 철회 이력은 별도로 관리한다.
BEGIN;
SET LOCAL lock_timeout='5s';
CREATE TABLE IF NOT EXISTS private.document_acceptances (
  user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  terms_version text NOT NULL,
  privacy_version text NOT NULL,
  agreed_at timestamptz NOT NULL,
  PRIMARY KEY (user_id,terms_version,privacy_version)
);
REVOKE ALL ON private.document_acceptances FROM PUBLIC,anon,authenticated;
ALTER TABLE private.document_acceptances ENABLE ROW LEVEL SECURITY;

-- 가입 시점과 개정 전 기록을 보존한다. 같은 버전을 다시 눌러도 동의 시각을 바꾸지 않는다.
CREATE OR REPLACE FUNCTION private.keep_document_acceptance() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
BEGIN
  INSERT INTO private.document_acceptances VALUES (NEW.user_id,NEW.terms_version,NEW.privacy_version,NEW.agreed_at)
  ON CONFLICT DO NOTHING;
  RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION private.keep_document_acceptance() FROM PUBLIC,anon,authenticated;
DROP TRIGGER IF EXISTS keep_document_acceptance ON public.user_consents;
CREATE TRIGGER keep_document_acceptance AFTER INSERT OR UPDATE OF terms_version,privacy_version
  ON public.user_consents FOR EACH ROW EXECUTE FUNCTION private.keep_document_acceptance();
INSERT INTO private.document_acceptances SELECT user_id,terms_version,privacy_version,agreed_at
  FROM public.user_consents ON CONFLICT DO NOTHING;

CREATE OR REPLACE FUNCTION public.accept_required_documents(
  p_user uuid, p_terms text, p_privacy text, p_terms_accepted boolean, p_privacy_accepted boolean
) RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
BEGIN
  IF auth.uid() IS NULL OR auth.uid() IS DISTINCT FROM p_user THEN
    RAISE SQLSTATE '42501' USING MESSAGE='계정을 다시 확인해 주세요.';
  END IF;
  IF p_terms IS DISTINCT FROM '2026-12-17' OR p_privacy IS DISTINCT FROM '2026-12-23'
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
