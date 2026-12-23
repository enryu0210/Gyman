-- 가입과 설정 변경을 분리한다. 다른 기기의 오래된 가입 요청으로 철회가 취소되면 안 된다.
BEGIN;
SET LOCAL lock_timeout = '5s';

ALTER TABLE public.user_consents
  ADD COLUMN IF NOT EXISTS sensitive_withdrawn_at timestamptz,
  ADD COLUMN IF NOT EXISTS sensitive_revision integer NOT NULL DEFAULT 0;

COMMENT ON COLUMN public.user_consents.sensitive_withdrawn_at IS
  '마지막 철회 시각. 재동의해도 보존하며 현재 동의는 버전과 동의 시각으로 판단한다.';
COMMENT ON COLUMN public.user_consents.sensitive_revision IS
  '설정 변경 충돌 감지용. 기존 기록 및 가입 시 0부터 시작한다.';

-- 구버전의 가입 upsert는 새 행만 만들 수 있다. 기존 행 수정은 본인 전용 함수에서만 허용한다.
DROP POLICY IF EXISTS consent_self_rw ON public.user_consents;
DROP POLICY IF EXISTS consent_self_read ON public.user_consents;
DROP POLICY IF EXISTS consent_self_insert ON public.user_consents;
CREATE POLICY consent_self_read ON public.user_consents FOR SELECT TO authenticated
  USING (user_id = (SELECT auth.uid()));
CREATE POLICY consent_self_insert ON public.user_consents FOR INSERT TO authenticated
  WITH CHECK (user_id = (SELECT auth.uid()));
REVOKE ALL ON public.user_consents FROM PUBLIC, anon, authenticated;
GRANT SELECT, INSERT (user_id, terms_version, privacy_version, sensitive_version, sensitive_agreed_at),
  UPDATE (user_id, terms_version, privacy_version, sensitive_version, sensitive_agreed_at)
  ON public.user_consents TO authenticated;

CREATE OR REPLACE FUNCTION private.initial_sensitive_consent() RETURNS trigger
LANGUAGE plpgsql SET search_path = '' AS $$
BEGIN
  -- 단말 시계나 요청이 보낸 날짜는 동의 시각의 근거로 사용하지 않는다.
  IF NEW.sensitive_version IS NOT NULL AND NEW.sensitive_version <> '2026-08-10' THEN
    RAISE EXCEPTION '민감정보 동의 문구를 새로 확인해 주세요.' USING ERRCODE='PT409';
  END IF;
  NEW.sensitive_agreed_at := CASE WHEN NEW.sensitive_version IS NOT NULL THEN clock_timestamp() END;
  RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION private.initial_sensitive_consent() FROM PUBLIC, anon, authenticated;
DROP TRIGGER IF EXISTS initial_sensitive_consent ON public.user_consents;
CREATE TRIGGER initial_sensitive_consent BEFORE INSERT ON public.user_consents
  FOR EACH ROW EXECUTE FUNCTION private.initial_sensitive_consent();

CREATE OR REPLACE FUNCTION public.set_my_sensitive_consent(
  p_agree boolean, p_version text, p_expected_revision integer, p_expected_user uuid
) RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE
  owner_id uuid := auth.uid();
  consent public.user_consents%ROWTYPE;
BEGIN
  -- 확인창을 열어 둔 동안 계정이 바뀌어도 새로운 계정의 선택을 바꾸지 않는다.
  IF owner_id IS NULL OR p_expected_user IS DISTINCT FROM owner_id THEN
    RAISE EXCEPTION '본인 계정에서만 변경할 수 있습니다.' USING ERRCODE='42501';
  END IF;
  IF p_agree IS NULL OR (p_agree AND p_version IS DISTINCT FROM '2026-08-10') THEN
    RAISE EXCEPTION '최신 동의 내용을 확인해 주세요.' USING ERRCODE='PT400';
  END IF;
  SELECT * INTO consent FROM public.user_consents WHERE user_id=owner_id FOR UPDATE;
  IF NOT FOUND OR consent.sensitive_revision IS DISTINCT FROM p_expected_revision THEN
    RAISE EXCEPTION '현재 동의 상태를 다시 확인해 주세요.' USING ERRCODE='PT409';
  END IF;
  IF p_agree = (consent.sensitive_version IS NOT NULL AND consent.sensitive_agreed_at IS NOT NULL)
    THEN RETURN; END IF;

  UPDATE public.user_consents SET
    sensitive_version = CASE WHEN p_agree THEN p_version END,
    sensitive_agreed_at = CASE WHEN p_agree THEN clock_timestamp() END,
    sensitive_withdrawn_at = CASE WHEN p_agree THEN sensitive_withdrawn_at ELSE clock_timestamp() END,
    sensitive_revision = sensitive_revision + 1
  WHERE user_id=owner_id;
END;
$$;
REVOKE ALL ON FUNCTION public.set_my_sensitive_consent(boolean,text,integer,uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.set_my_sensitive_consent(boolean,text,integer,uuid) TO authenticated;

-- 담당자에게 동의 문서, 시각, 철회 이력은 공개하지 않는다. 미가입자는 AI 근거에서 제외한다.
CREATE OR REPLACE FUNCTION public.member_sensitive_consent(p_member_id uuid)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$
  SELECT public.is_member_of_trainer(p_member_id) AND EXISTS (
    SELECT 1 FROM public.member_profiles m JOIN public.user_consents c ON c.user_id=m.user_id
    WHERE m.id=p_member_id AND m.deleted_at IS NULL
      AND c.sensitive_version IS NOT NULL AND c.sensitive_agreed_at IS NOT NULL
  );
$$;
REVOKE ALL ON FUNCTION public.member_sensitive_consent(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.member_sensitive_consent(uuid) TO authenticated;

NOTIFY pgrst, 'reload schema';
COMMIT;
