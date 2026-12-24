-- 사진 동의와 일반 건강정보 동의를 분리한다. 기존 공개 기록은 철회로 지우지 않는다.
BEGIN;
SET LOCAL lock_timeout='5s';

ALTER TABLE public.member_profiles
  ADD COLUMN IF NOT EXISTS photo_consent_changed_at timestamptz;

-- 직접 UPDATE 권한은 0046처럼 허용 목록에만 둔다. 아래 두 컬럼은 본인 전용 함수가 바꾼다.
REVOKE UPDATE(body_photo_consent,photo_consent_changed_at) ON public.member_profiles FROM PUBLIC,anon,authenticated;
CREATE OR REPLACE FUNCTION private.guard_member_changes() RETURNS trigger
LANGUAGE plpgsql SET search_path='' AS $$
BEGIN
  IF OLD.user_id=auth.uid()
     AND (to_jsonb(NEW)-'ai_consent_member_optout'-'ai_consent_effective'-'body_photo_consent'-'photo_consent_changed_at')
      IS DISTINCT FROM (to_jsonb(OLD)-'ai_consent_member_optout'-'ai_consent_effective'-'body_photo_consent'-'photo_consent_changed_at') THEN
    RAISE EXCEPTION '회원 정보는 담당 트레이너가 변경합니다.' USING ERRCODE='42501';
  END IF;
  RETURN NEW;
END;
$$;

-- 초대 전 대리 동의나 담당자 변경 후 동의 재사용을 막는다.
CREATE OR REPLACE FUNCTION private.reset_photo_consent() RETURNS trigger
LANGUAGE plpgsql SET search_path='' AS $$
BEGIN
  IF TG_OP='INSERT' OR OLD.user_id IS DISTINCT FROM NEW.user_id
    OR OLD.assigned_trainer_id IS DISTINCT FROM NEW.assigned_trainer_id
    OR NEW.deleted_at IS NOT NULL THEN
    NEW.body_photo_consent:=false;
    NEW.photo_consent_changed_at:=NULL;
  END IF;
  RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION private.reset_photo_consent() FROM PUBLIC,anon,authenticated;
DROP TRIGGER IF EXISTS reset_photo_consent ON public.member_profiles;
CREATE TRIGGER reset_photo_consent BEFORE INSERT OR UPDATE OF user_id,assigned_trainer_id,deleted_at
  ON public.member_profiles FOR EACH ROW EXECUTE FUNCTION private.reset_photo_consent();

CREATE OR REPLACE FUNCTION public.set_my_photo_consent(p_member uuid,p_agree boolean,p_previous timestamptz)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
BEGIN
  IF p_agree IS NULL OR NOT EXISTS (
    SELECT FROM public.member_profiles WHERE user_id=auth.uid() AND deleted_at IS NULL AND id=p_member
      AND photo_consent_changed_at IS NOT DISTINCT FROM p_previous FOR UPDATE
  ) THEN RAISE SQLSTATE 'PT409' USING MESSAGE='동의 상태를 새로 확인해 주세요.'; END IF;
  IF p_agree AND NOT private.health_record_allowed(p_member,false) THEN
    RAISE SQLSTATE 'PT403' USING MESSAGE='설정에서 건강정보 처리에 먼저 동의해 주세요.';
  END IF;
  UPDATE public.member_profiles SET body_photo_consent=p_agree,photo_consent_changed_at=clock_timestamp()
    WHERE id=p_member;
END;
$$;
REVOKE ALL ON FUNCTION public.set_my_photo_consent(uuid,boolean,timestamptz) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.set_my_photo_consent(uuid,boolean,timestamptz) TO authenticated;

-- 파일 업로드와 분석 행 저장 사이에도 회원이 철회하거나 인계될 수 있다.
CREATE OR REPLACE FUNCTION public.can_add_body_photo(p_member uuid) RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
BEGIN
  IF NOT EXISTS (SELECT FROM public.member_profiles WHERE id=p_member AND deleted_at IS NULL
    AND user_id IS NOT NULL AND body_photo_consent AND photo_consent_changed_at IS NOT NULL
    AND public.current_user_role()='trainer' AND public.is_member_of_trainer(id) FOR SHARE)
    THEN RETURN false; END IF;
  RETURN private.health_record_allowed(p_member,false);
END;
$$;
REVOKE ALL ON FUNCTION public.can_add_body_photo(uuid) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.can_add_body_photo(uuid) TO authenticated;

DROP POLICY IF EXISTS photo_capture ON storage.objects;
CREATE POLICY photo_capture ON storage.objects AS RESTRICTIVE FOR INSERT TO authenticated
  WITH CHECK (CASE WHEN bucket_id='body-photos' THEN
    name ~ '^[a-f0-9-]{36}/[a-f0-9-]{36}/(front|side|back)\.jpg$'
    AND public.can_add_body_photo(((storage.foldername(name))[1])::uuid)
    AND NOT EXISTS (SELECT FROM public.body_assessments a WHERE a.id::text=(storage.foldername(name))[2])
  ELSE true END);
DROP POLICY IF EXISTS photo_immutable ON storage.objects;
CREATE POLICY photo_immutable ON storage.objects AS RESTRICTIVE FOR UPDATE TO authenticated
  USING (bucket_id<>'body-photos') WITH CHECK (bucket_id<>'body-photos');

-- 검수 뒤 사진·날짜를 바꿔 미검수 사진이 노출되는 일을 차단한다.
REVOKE UPDATE ON public.body_assessments FROM PUBLIC,anon,authenticated;
GRANT UPDATE(trainer_comment) ON public.body_assessments TO authenticated;
DROP POLICY IF EXISTS photo_draft ON public.body_assessments;
CREATE POLICY photo_draft ON public.body_assessments AS RESTRICTIVE FOR INSERT TO authenticated
  WITH CHECK (trainer_comment IS NULL AND recorded_by=auth.uid() AND ai_result IS NULL
    AND public.can_add_body_photo(member_id) AND assessed_at<=now()+interval '1 day'
    AND jsonb_typeof(photos)='object' AND photos<>'{}'::jsonb);

-- 1회에 1장씩 검수한다. 지난 기록의 여러 방향 사진은 읽을 수 있다.
CREATE OR REPLACE FUNCTION private.validate_photo_draft() RETURNS trigger
LANGUAGE plpgsql SET search_path='' AS $$
DECLARE
  direction text;
  object_key text;
BEGIN
  IF current_user<>'authenticated' THEN RETURN NEW; END IF;
  FOR direction,object_key IN SELECT * FROM jsonb_each_text(NEW.photos) LOOP
    IF direction NOT IN ('front','side','back') OR NEW.photos<>jsonb_build_object(direction,object_key)
       OR object_key IS DISTINCT FROM NEW.member_id::text||'/'||NEW.id::text||'/'||direction||'.jpg'
       OR NOT EXISTS (SELECT FROM storage.objects WHERE bucket_id='body-photos'
         AND name=object_key AND owner_id=auth.uid()::text) THEN
      RAISE SQLSTATE 'PT403' USING MESSAGE='저장된 사진을 확인해 주세요.';
    END IF;
  END LOOP;
  RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION private.validate_photo_draft() FROM PUBLIC,anon,authenticated;
DROP TRIGGER IF EXISTS validate_photo_draft ON public.body_assessments;
CREATE TRIGGER validate_photo_draft BEFORE INSERT ON public.body_assessments
  FOR EACH ROW EXECUTE FUNCTION private.validate_photo_draft();

DROP POLICY IF EXISTS photo_review ON public.body_assessments;
CREATE POLICY photo_review ON public.body_assessments AS RESTRICTIVE FOR UPDATE TO authenticated
  USING (true) WITH CHECK (trainer_comment IS NULL OR (
    length(trainer_comment)<=500 AND trainer_comment ~ '[^[:space:]]'
    AND public.can_add_body_photo(member_id)));
-- 건강정보 동의를 철회한 뒤에도 공개 취소는 가능해야 한다.
DROP TRIGGER IF EXISTS guard_health_record ON public.body_assessments;
CREATE TRIGGER guard_health_record AFTER INSERT ON public.body_assessments
  FOR EACH ROW EXECUTE FUNCTION private.guard_health_record();
DROP TRIGGER IF EXISTS guard_health_review ON public.body_assessments;
CREATE TRIGGER guard_health_review AFTER UPDATE OF trainer_comment,photos,ai_result,member_id ON public.body_assessments
  FOR EACH ROW WHEN (NEW.trainer_comment IS NOT NULL OR OLD.photos IS DISTINCT FROM NEW.photos
    OR OLD.ai_result IS DISTINCT FROM NEW.ai_result OR OLD.member_id IS DISTINCT FROM NEW.member_id)
  EXECUTE FUNCTION private.guard_health_record();
NOTIFY pgrst,'reload schema';
COMMIT;
