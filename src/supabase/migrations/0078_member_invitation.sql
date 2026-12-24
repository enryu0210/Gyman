-- 기존 미사용 코드는 새 수신자를 증명할 수 없다. 적용 전 재발급 일정과 앱 버전을 맞춘다.
BEGIN;
SET LOCAL lock_timeout='5s';

-- 회원 명단과 별도 보관한다. 코드와 이메일을 각각 보관하지 않고 둘을 결합한 값만 비교한다.
CREATE TABLE private.member_invitations (
  member_id uuid PRIMARY KEY REFERENCES public.member_profiles(id) ON DELETE CASCADE,
  issued_by uuid NOT NULL REFERENCES public.trainer_profiles(user_id),
  proof bytea NOT NULL UNIQUE,
  expires_at timestamptz NOT NULL
);
ALTER TABLE private.member_invitations ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON private.member_invitations FROM PUBLIC, anon, authenticated;

CREATE FUNCTION private.member_invite_proof(p_code text,p_email text)
RETURNS bytea LANGUAGE sql IMMUTABLE STRICT SET search_path='' AS $$
  SELECT sha256(convert_to(upper(btrim(p_code)) || ':' || lower(btrim(p_email)),'UTF8'))
$$;
REVOKE ALL ON FUNCTION private.member_invite_proof(text,text) FROM PUBLIC, anon, authenticated;

-- 이전 앱이나 인수인계 함수가 임시 값을 써도 명단에는 어떤 코드도 남기지 않는다.
ALTER TABLE public.member_profiles ALTER COLUMN invite_code DROP DEFAULT;
UPDATE public.member_profiles SET invite_code=NULL WHERE invite_code IS NOT NULL;

CREATE FUNCTION private.clear_member_invitation() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
BEGIN
  NEW.invite_code := NULL;
  IF TG_OP='UPDATE' AND (NEW.user_id, NEW.assigned_trainer_id, NEW.created_by_trainer_id, NEW.center_id, NEW.deleted_at)
    IS DISTINCT FROM (OLD.user_id, OLD.assigned_trainer_id, OLD.created_by_trainer_id, OLD.center_id, OLD.deleted_at) THEN
    DELETE FROM private.member_invitations WHERE member_id=OLD.id;
  END IF;
  RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION private.clear_member_invitation() FROM PUBLIC, anon, authenticated;
CREATE TRIGGER clear_member_invitation BEFORE INSERT OR UPDATE OF invite_code, user_id,
  assigned_trainer_id, created_by_trainer_id, center_id, deleted_at ON public.member_profiles
  FOR EACH ROW EXECUTE FUNCTION private.clear_member_invitation();

-- 센터 열람 자격과 초대 발급 자격은 분리한다. 발급·취소·연결은 같은 회원 행에서 직렬화한다.
CREATE FUNCTION private.lock_invitation_member(p_member uuid) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
BEGIN
  PERFORM 1 FROM public.member_profiles m
    JOIN public.trainer_profiles t ON t.user_id=coalesce(m.assigned_trainer_id,m.created_by_trainer_id)
    WHERE m.id=p_member AND m.user_id IS NULL AND m.deleted_at IS NULL
      AND m.offline_consent_confirmed_at IS NOT NULL AND t.user_id=auth.uid()
      AND m.center_id IS NOT DISTINCT FROM t.center_id AND t.deleted_at IS NULL
      AND NOT public.is_my_trainer_paused()
      AND (m.center_id IS NULL OR EXISTS(SELECT FROM public.centers WHERE id=m.center_id AND deleted_at IS NULL))
    FOR UPDATE OF m;
  IF NOT FOUND THEN
    RAISE EXCEPTION '담당 회원과 가입·동의 상태를 확인해 주세요.' USING ERRCODE='42501';
  END IF;
END;
$$;
REVOKE ALL ON FUNCTION private.lock_invitation_member(uuid) FROM PUBLIC, anon, authenticated;

CREATE FUNCTION public.issue_member_invite(p_member uuid,p_email text) RETURNS text
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE
  code text := 'MEM-' || upper(replace(gen_random_uuid()::text,'-',''));
BEGIN
  IF p_email IS NULL OR length(p_email)>254 OR btrim(p_email) !~ '^[^[:space:]@]+@[^[:space:]@]+[.][^[:space:]@]+$' THEN
    RAISE EXCEPTION '가입할 이메일을 확인해 주세요.' USING ERRCODE='22023';
  END IF;
  PERFORM private.lock_invitation_member(p_member);
  INSERT INTO private.member_invitations(member_id,issued_by,proof,expires_at)
    VALUES(p_member,auth.uid(),private.member_invite_proof(code,p_email),clock_timestamp()+interval '72 hours')
    ON CONFLICT(member_id) DO UPDATE SET issued_by=excluded.issued_by,
      proof=excluded.proof, expires_at=excluded.expires_at;
  RETURN code;
END;
$$;

CREATE FUNCTION public.cancel_member_invite(p_member uuid) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
BEGIN
  PERFORM private.lock_invitation_member(p_member);
  DELETE FROM private.member_invitations WHERE member_id=p_member;
END;
$$;

-- 사전 확인에는 이름이나 소속, 해당 이메일의 다른 가입 상태를 반환하지 않는다.
CREATE FUNCTION private.pending_member_invite(p_code text,p_email text) RETURNS uuid
LANGUAGE sql VOLATILE SECURITY DEFINER SET search_path='' AS $$
  SELECT m.id FROM private.member_invitations i
    JOIN public.member_profiles m ON i.member_id=m.id
    JOIN public.trainer_profiles t ON t.user_id=i.issued_by
    WHERE i.proof=private.member_invite_proof(p_code,p_email) AND i.expires_at>clock_timestamp()
      AND m.user_id IS NULL AND m.deleted_at IS NULL AND m.offline_consent_confirmed_at IS NOT NULL
      AND t.user_id=coalesce(m.assigned_trainer_id,m.created_by_trainer_id)
      AND t.center_id IS NOT DISTINCT FROM m.center_id AND t.deleted_at IS NULL
      AND (m.center_id IS NULL OR EXISTS(SELECT FROM public.centers WHERE id=m.center_id AND deleted_at IS NULL))
      AND NOT EXISTS (SELECT FROM private.center_trainer_pauses WHERE trainer_id=i.issued_by)
$$;
REVOKE ALL ON FUNCTION private.pending_member_invite(text,text) FROM PUBLIC, anon, authenticated;

DROP FUNCTION public.verify_invite_code(text);
CREATE FUNCTION public.verify_invite_code(p_code text,p_email text) RETURNS boolean
LANGUAGE sql VOLATILE SECURITY DEFINER SET search_path='' AS $$
  SELECT private.pending_member_invite(p_code,p_email) IS NOT NULL
$$;

-- 이메일은 인증 DB에서 읽는다. 담당자 변경이나 재발급을 기다렸다면 잠금 후 다시 검사한다.
CREATE OR REPLACE FUNCTION public.claim_member_profile(p_code text) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE
  actor uuid := auth.uid();
  recipient text;
  member uuid;
BEGIN
  SELECT email INTO recipient FROM auth.users WHERE id=actor FOR UPDATE;
  IF NOT private.confirmed_account(actor)
    OR EXISTS(SELECT FROM public.trainer_profiles WHERE user_id=actor)
    OR EXISTS(SELECT FROM public.admin_profiles WHERE user_id=actor)
    OR EXISTS(SELECT FROM public.member_profiles WHERE user_id=actor AND deleted_at IS NULL)
  THEN RETURN NULL; END IF;
  member := private.pending_member_invite(p_code,recipient);
  IF member IS NULL THEN RETURN NULL; END IF;
  PERFORM 1 FROM public.member_profiles WHERE id=member FOR UPDATE;
  IF NOT FOUND OR member IS DISTINCT FROM private.pending_member_invite(p_code,recipient)
    THEN RETURN NULL; END IF;
  UPDATE public.member_profiles SET user_id=actor WHERE id=member AND user_id IS NULL;
  IF NOT FOUND THEN RETURN NULL; END IF;
  RETURN member;
END;
$$;

REVOKE ALL ON FUNCTION public.issue_member_invite(uuid,text),public.cancel_member_invite(uuid),
  public.claim_member_profile(text),public.verify_invite_code(text,text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.issue_member_invite(uuid,text),public.cancel_member_invite(uuid),
  public.claim_member_profile(text),public.verify_invite_code(text,text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.verify_invite_code(text,text) TO anon;

-- 만료 시점부터 즉시 거절한다. 쓰이지 않은 비교값은 주기적으로 정리한다.
SELECT cron.schedule('gyman-expire-member-invitations','17 * * * *',
  'DELETE FROM private.member_invitations WHERE expires_at<=now()');
NOTIFY pgrst,'reload schema';
COMMIT;
