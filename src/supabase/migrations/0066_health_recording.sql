-- 앱 버전과 관계없이 새 건강 기록을 막는다. 철회가 기존 자료의 삭제 요청을 대신하지는 않는다.
BEGIN;
SET LOCAL lock_timeout = '5s';

-- 기록 도중 철회가 먼저 완료됐다면 새 상태로 검사한다. 미가입자는 기존 대면 확인만 인정한다.
CREATE OR REPLACE FUNCTION private.health_record_allowed(member_id uuid, allow_offline boolean)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE
  account_id uuid;
  offline_confirmed boolean;
  agreed boolean;
BEGIN
  SELECT m.user_id, m.offline_consent_confirmed_at IS NOT NULL INTO account_id, offline_confirmed
    FROM public.member_profiles m WHERE m.id=member_id AND m.deleted_at IS NULL FOR SHARE;
  IF NOT FOUND THEN RETURN false; END IF;
  IF account_id IS NULL THEN RETURN allow_offline AND offline_confirmed; END IF;
  SELECT c.sensitive_version IS NOT NULL AND c.sensitive_agreed_at IS NOT NULL INTO agreed
    FROM public.user_consents c WHERE c.user_id=account_id FOR SHARE;
  RETURN coalesce(agreed,false);
END;
$$;
REVOKE ALL ON FUNCTION private.health_record_allowed(uuid,boolean) FROM PUBLIC, anon, authenticated;

-- 계약 전에도 직접 등록한 회원은 편집할 수 있다. 그 외에는 미동의와 같은 응답만 돌려준다.
CREATE OR REPLACE FUNCTION public.can_record_member_health(p_member_id uuid)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM public.member_profiles m WHERE m.id=p_member_id AND m.deleted_at IS NULL
      AND (coalesce(m.assigned_trainer_id,m.created_by_trainer_id)=auth.uid()
           OR public.is_member_of_trainer(m.id))
  ) THEN RETURN false; END IF;
  RETURN private.health_record_allowed(p_member_id,true);
END;
$$;
REVOKE ALL ON FUNCTION public.can_record_member_health(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.can_record_member_health(uuid) TO authenticated;

-- 파일 저장과 DB 등록은 별개 요청이다. 파일만 먼저 올라가는 경우도 막고, 삭제는 허용한다.
DROP POLICY IF EXISTS health_upload ON storage.objects;
CREATE POLICY health_upload ON storage.objects AS RESTRICTIVE FOR INSERT TO authenticated
  WITH CHECK (CASE WHEN bucket_id IN ('body-photos','class-videos')
    THEN public.can_record_member_health(((storage.foldername(name))[1])::uuid) ELSE true END);
DROP POLICY IF EXISTS health_replace ON storage.objects;
CREATE POLICY health_replace ON storage.objects AS RESTRICTIVE FOR UPDATE TO authenticated
  USING (true) WITH CHECK (CASE WHEN bucket_id IN ('body-photos','class-videos')
    THEN public.can_record_member_health(((storage.foldername(name))[1])::uuid) ELSE true END);

-- AFTER에서 실제 변경분을 검사해야 upsert로 기존 기록의 운동 종목만 고칠 때도 통과한다.
CREATE OR REPLACE FUNCTION private.guard_health_record() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE
  target uuid;
BEGIN
  CASE TG_TABLE_NAME
    WHEN 'member_profiles' THEN
      IF (NEW.injury_history IS NULL OR NEW.injury_history IS NOT DISTINCT FROM OLD.injury_history)
         AND (NEW.body_features IS NULL OR NEW.body_features IS NOT DISTINCT FROM OLD.body_features)
        THEN RETURN NULL; END IF;
      target := NEW.id;
    WHEN 'session_records' THEN
      IF NEW.condition IS NULL AND NEW.pain IS NULL THEN RETURN NULL; END IF;
      IF NEW.session_id=OLD.session_id
         AND (NEW.condition IS NULL OR NEW.condition IS NOT DISTINCT FROM OLD.condition)
         AND (NEW.pain IS NULL OR NEW.pain IS NOT DISTINCT FROM OLD.pain)
        THEN RETURN NULL; END IF;
      SELECT c.member_id INTO target FROM public.sessions s
        JOIN public.pt_contracts c ON c.id=s.contract_id WHERE s.id=NEW.session_id;
    WHEN 'class_videos' THEN
      -- 수업·계정 삭제에 따른 외래키 해제는 영상을 새로 수집하는 작업이 아니다.
      IF TG_OP='UPDATE' AND (NEW.session_id IS NULL OR NEW.session_id=OLD.session_id)
         AND (NEW.uploaded_by IS NULL OR NEW.uploaded_by=OLD.uploaded_by)
         AND (to_jsonb(NEW)-'session_id'-'uploaded_by') =
             (to_jsonb(OLD)-'session_id'-'uploaded_by') THEN RETURN NULL; END IF;
      target := NEW.member_id;
    WHEN 'class_video_marks' THEN
      SELECT member_id INTO target FROM public.class_videos WHERE id=NEW.video_id;
    WHEN 'member_conditions' THEN
      -- 해제와 인수인계로 전용 메모를 비우는 작업은 막지 않는다.
      IF NEW.member_id=OLD.member_id AND (NOT NEW.active OR OLD.active)
         AND (NEW.code,NEW.source,NEW.label,NEW.member_note)
           IS NOT DISTINCT FROM (OLD.code,OLD.source,OLD.label,OLD.member_note)
         AND (NEW.trainer_note IS NULL OR NEW.trainer_note IS NOT DISTINCT FROM OLD.trainer_note)
        THEN RETURN NULL; END IF;
      target := NEW.member_id;
    ELSE target := NEW.member_id;
  END CASE;
  IF NOT private.health_record_allowed(target,true) THEN
    RAISE SQLSTATE 'PT403' USING MESSAGE='회원의 건강정보 처리 동의가 필요합니다. 동의 상태를 확인해 주세요.';
  END IF;
  RETURN NULL;
END;
$$;
REVOKE ALL ON FUNCTION private.guard_health_record() FROM PUBLIC, anon, authenticated;
DROP TRIGGER IF EXISTS guard_health_record ON public.member_profiles;
CREATE TRIGGER guard_health_record AFTER INSERT OR UPDATE OF injury_history,body_features
  ON public.member_profiles FOR EACH ROW EXECUTE FUNCTION private.guard_health_record();
DROP TRIGGER IF EXISTS guard_health_record ON public.session_records;
CREATE TRIGGER guard_health_record AFTER INSERT OR UPDATE OF session_id,condition,pain
  ON public.session_records FOR EACH ROW EXECUTE FUNCTION private.guard_health_record();
DO $$
DECLARE item text;
BEGIN
  FOREACH item IN ARRAY ARRAY['body_measurements','body_assessments','class_videos','class_video_marks','member_conditions']
  LOOP
    EXECUTE format('DROP TRIGGER IF EXISTS guard_health_record ON public.%I',item);
    EXECUTE format('CREATE TRIGGER guard_health_record AFTER INSERT OR UPDATE ON public.%I
      FOR EACH ROW EXECUTE FUNCTION private.guard_health_record()',item);
  END LOOP;
END;
$$;

-- 건강정보 사용 여부는 생성 시점에만 기록한다. 모델 응답을 기다리는 중의 철회와 발송 직전 철회도 확인한다.
ALTER TABLE public.outgoing_notifications ADD COLUMN IF NOT EXISTS uses_sensitive_data boolean;
ALTER TABLE public.member_notes ADD COLUMN IF NOT EXISTS uses_sensitive_data boolean;
CREATE OR REPLACE FUNCTION private.guard_sensitive_draft() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE
  target uuid;
BEGIN
  IF TG_TABLE_NAME='outgoing_notifications' THEN
    IF TG_OP='UPDATE' THEN
      IF OLD.uses_sensitive_data IS DISTINCT FROM NEW.uses_sensitive_data THEN
        RAISE SQLSTATE '42501' USING MESSAGE='초안의 건강정보 사용 여부는 변경할 수 없습니다.';
      END IF;
      IF NEW.status NOT IN ('approved','sent') OR OLD.status=NEW.status THEN RETURN NULL; END IF;
    END IF;
    target := NEW.target_member_id;
    -- 구버전 초안은 사용 여부가 없다. 철회한 적이 있는 회원의 옛 AI 안내는 재생성한다.
    IF NEW.uses_sensitive_data IS NULL AND NEW.ai_generated AND EXISTS (
      SELECT 1 FROM public.member_profiles m JOIN public.user_consents c ON c.user_id=m.user_id
        WHERE m.id=target AND c.sensitive_withdrawn_at IS NOT NULL
          AND NEW.created_at <= c.sensitive_withdrawn_at
    ) THEN RAISE SQLSTATE 'PT409' USING MESSAGE='동의 철회 전 초안입니다. 새로 작성해 주세요.'; END IF;
  ELSE
    target := NEW.member_id;
  END IF;
  IF NEW.uses_sensitive_data IS TRUE AND NOT private.health_record_allowed(target,false) THEN
    RAISE SQLSTATE 'PT409' USING MESSAGE='건강정보 동의가 변경되었습니다. 초안을 다시 작성해 주세요.';
  END IF;
  RETURN NULL;
END;
$$;
REVOKE ALL ON FUNCTION private.guard_sensitive_draft() FROM PUBLIC, anon, authenticated;
DROP TRIGGER IF EXISTS guard_sensitive_draft ON public.outgoing_notifications;
CREATE TRIGGER guard_sensitive_draft AFTER INSERT OR UPDATE OF status,uses_sensitive_data
  ON public.outgoing_notifications FOR EACH ROW EXECUTE FUNCTION private.guard_sensitive_draft();
DROP TRIGGER IF EXISTS guard_sensitive_draft ON public.member_notes;
CREATE TRIGGER guard_sensitive_draft AFTER INSERT ON public.member_notes
  FOR EACH ROW EXECUTE FUNCTION private.guard_sensitive_draft();

-- 컨디션 저장이 거절되면 수업 완료와 횟수 차감도 함께 취소해야 한다. 기존 RLS는 그대로 적용한다.
CREATE OR REPLACE FUNCTION public.save_session_record(p_session_id uuid, p_session jsonb, p_record jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path = '' AS $$
DECLARE
  lesson public.sessions%ROWTYPE;
  entry public.session_records%ROWTYPE;
BEGIN
  UPDATE public.sessions SET scheduled_at=(p_session->>'scheduled_at')::timestamptz,
    status='done',
    recorded_at=CASE WHEN status='done' THEN recorded_at ELSE now() END,
    recorded_by_trainer_id=CASE WHEN status='done' THEN recorded_by_trainer_id ELSE auth.uid() END
    WHERE id=p_session_id AND (status='done' OR p_session->>'status'='done')
      AND EXISTS (SELECT 1 FROM public.pt_contracts c
        WHERE c.id=sessions.contract_id AND c.trainer_id=auth.uid() AND c.deleted_at IS NULL)
    RETURNING * INTO lesson;
  IF NOT FOUND THEN RAISE SQLSTATE 'PT409' USING MESSAGE='수업 상태를 다시 확인해 주세요.'; END IF;
  INSERT INTO public.session_records(session_id,exercises,condition,pain,next_memo)
    VALUES(p_session_id,p_record->'exercises',p_record->>'condition',p_record->>'pain',p_record->>'next_memo')
    ON CONFLICT(session_id) DO UPDATE SET exercises=excluded.exercises,condition=excluded.condition,
      pain=excluded.pain,next_memo=excluded.next_memo
    RETURNING * INTO entry;
  RETURN jsonb_build_object('session',to_jsonb(lesson),'record',to_jsonb(entry));
END;
$$;
REVOKE ALL ON FUNCTION public.save_session_record(uuid,jsonb,jsonb) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.save_session_record(uuid,jsonb,jsonb) TO authenticated;

NOTIFY pgrst, 'reload schema';
COMMIT;
