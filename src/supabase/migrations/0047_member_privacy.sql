-- 미가입 회원의 동의 확인은 최초 1회만 기록한다. 확인자는 요청 본문이 아니라 로그인 계정이다.
BEGIN;
SET LOCAL lock_timeout = '5s';

CREATE OR REPLACE FUNCTION public.require_offline_consent_confirmation()
RETURNS trigger LANGUAGE plpgsql SET search_path = '' AS $$
BEGIN
  IF auth.uid() IS NULL THEN RETURN NEW; END IF;
  IF TG_OP = 'UPDATE' THEN
    IF NEW.offline_consent_confirmed_at IS NOT DISTINCT FROM OLD.offline_consent_confirmed_at
       AND NEW.offline_consent_confirmed_by IS NOT DISTINCT FROM OLD.offline_consent_confirmed_by THEN
      RETURN NEW;
    END IF;
    IF OLD.offline_consent_confirmed_at IS NOT NULL THEN
      RAISE EXCEPTION '기존 동의 확인 기록은 변경할 수 없습니다.' USING ERRCODE = '42501';
    END IF;
  END IF;
  IF public.current_user_role() IS DISTINCT FROM 'trainer' OR
     (NEW.created_by_trainer_id IS DISTINCT FROM auth.uid() AND NOT public.is_member_of_trainer(NEW.id)) THEN
    RAISE EXCEPTION '담당 트레이너가 확인해 주세요.' USING ERRCODE = '42501';
  END IF;
  IF NEW.offline_consent_confirmed_at IS NULL OR NEW.offline_consent_confirmed_at > now() + interval '5 minutes' THEN
    RAISE EXCEPTION '회원 본인에게 개인정보 수집·이용 동의를 받았는지 확인해 주세요.' USING ERRCODE = '23514';
  END IF;
  NEW.offline_consent_confirmed_at := now();
  NEW.offline_consent_confirmed_by := auth.uid();
  RETURN NEW;
END;
$$;
DROP TRIGGER IF EXISTS trg_require_offline_consent ON public.member_profiles;
CREATE TRIGGER trg_require_offline_consent
  BEFORE INSERT OR UPDATE OF offline_consent_confirmed_at, offline_consent_confirmed_by
  ON public.member_profiles FOR EACH ROW EXECUTE FUNCTION public.require_offline_consent_confirmation();

-- 서버에서만 호출한다. 인증 삭제가 늦게 실패해도 재시도할 수 있도록 요청 단위로 직렬화한다.
CREATE OR REPLACE FUNCTION public.prepare_member_deletion(
  p_user_id uuid, p_reason text, p_detail text
) RETURNS void LANGUAGE plpgsql SECURITY INVOKER SET search_path = '' AS $$
DECLARE
  profile_id uuid;
BEGIN
  IF p_user_id IS NULL THEN RAISE EXCEPTION '계정 정보가 없습니다.'; END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended(p_user_id::text, 0));
  IF EXISTS (SELECT 1 FROM public.trainer_profiles WHERE user_id = p_user_id)
     OR EXISTS (SELECT 1 FROM public.admin_profiles WHERE user_id = p_user_id) THEN
    RAISE EXCEPTION '관리자 또는 트레이너의 탈퇴는 운영자가 처리합니다.' USING ERRCODE = '42501';
  END IF;

  SELECT id INTO profile_id FROM public.member_profiles WHERE user_id = p_user_id FOR UPDATE;
  -- 회원 계정을 참조하는 양방향 메시지는 Auth 계정 삭제를 막는 외래키다.
  DELETE FROM public.messages WHERE sender_id = p_user_id OR receiver_id = p_user_id;
  IF profile_id IS NOT NULL THEN
    DELETE FROM public.self_workout_logs WHERE member_id = profile_id;
    -- 계약과 수업 내역의 참조는 유지하되, 초대 코드와 계정 연결을 모두 폐기한다.
    UPDATE public.member_profiles SET
      name = '(탈퇴한 회원)', phone = NULL, birth_date = NULL, goal = NULL,
      experience = NULL, injury_history = NULL, body_features = NULL, lifestyle = NULL,
      available_times = NULL, ai_consent = false, ai_consent_member_optout = false,
      invite_code = NULL, user_id = NULL, deleted_at = now()
    WHERE id = profile_id;
  END IF;

  -- 미연결 가입자의 탈퇴와 Auth 삭제 재시도도 허용한다. 재시도로 통계가 부풀지 않게 한다.
  IF NOT EXISTS (SELECT 1 FROM public.account_deletion_logs WHERE deleted_user_id = p_user_id) THEN
    INSERT INTO public.account_deletion_logs(deleted_user_id, role, reason, detail)
    VALUES (p_user_id, CASE WHEN profile_id IS NULL THEN 'unlinked' ELSE 'member' END,
            left(p_reason, 100), left(p_detail, 1000));
  END IF;
END;
$$;
REVOKE ALL ON FUNCTION public.prepare_member_deletion(uuid,text,text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.prepare_member_deletion(uuid,text,text) TO service_role;

NOTIFY pgrst, 'reload schema';
COMMIT;
