-- 입력 사본은 없애고, 검수 중인 본문과 AI가 처음 만든 별도 원본을 구분한다.
-- 적용 시 기존 입력과 만료분도 지운다. 사전 건수는 tests/ai_input_retention.sql에서 확인한다.
BEGIN;
SET LOCAL lock_timeout = '5s';

-- 예약이 없는 상태에서 보유 기간을 안내하는 일이 없도록 설치 여부부터 확인한다.
DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_extension WHERE extname='pg_cron') THEN
    RAISE EXCEPTION 'pg_cron 활성화 후 다시 적용해 주세요.';
  END IF;
END;
$$;

-- 감사용 사본만 지운 날이 회원에게 표시할 안내의 수정 일시가 되면 안 된다.
DROP TRIGGER IF EXISTS trg_outgoing_notifications_touch ON public.outgoing_notifications;
CREATE TRIGGER trg_outgoing_notifications_touch
  BEFORE UPDATE OF trainer_id,target_member_id,source_session_id,trigger_type,content,status,
    ai_generated,scheduled_for,approved_at,sent_at,send_channel,read_at,replaced_on_handover
  ON public.outgoing_notifications FOR EACH ROW EXECUTE FUNCTION public.touch_updated_at();

-- 구버전 함수가 입력 열을 보내도 폐기한다. 검수나 날짜 변경으로 보유 기간을 연장할 수 없다.
CREATE OR REPLACE FUNCTION private.guard_ai_notice_storage() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
BEGIN
  NEW.ai_prompt_snapshot := NULL;
  IF TG_OP='UPDATE' THEN
    IF NEW.created_at IS DISTINCT FROM OLD.created_at
      OR (NEW.ai_original_content IS NOT NULL AND
          (NEW.ai_original_content IS DISTINCT FROM OLD.ai_original_content
            OR NEW.target_member_id IS DISTINCT FROM OLD.target_member_id))
    THEN RAISE SQLSTATE '42501' USING MESSAGE='안내 생성 시각과 AI 원본은 바꿀 수 없습니다.'; END IF;
    RETURN NEW;
  END IF;
  IF NEW.ai_original_content IS NOT NULL THEN
    -- 탈퇴와 생성이 겹치면 먼저 끝난 작업에 맞춰 원본이 다시 생기지 않게 한다.
    PERFORM 1 FROM public.member_profiles m
      WHERE m.id=NEW.target_member_id AND m.deleted_at IS NULL FOR SHARE;
    IF NOT FOUND THEN
      RAISE SQLSTATE 'PT409' USING MESSAGE='회원 상태가 변경되었습니다.';
    END IF;
    NEW.created_at := least(NEW.created_at,statement_timestamp());
  END IF;
  RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION private.guard_ai_notice_storage() FROM PUBLIC, anon, authenticated;
DROP TRIGGER IF EXISTS guard_ai_notice_storage ON public.outgoing_notifications;
CREATE TRIGGER guard_ai_notice_storage
  BEFORE INSERT OR UPDATE OF ai_prompt_snapshot,ai_original_content,created_at,target_member_id
  ON public.outgoing_notifications FOR EACH ROW EXECUTE FUNCTION private.guard_ai_notice_storage();

UPDATE public.outgoing_notifications SET ai_prompt_snapshot=NULL WHERE ai_prompt_snapshot IS NOT NULL;
ALTER TABLE public.outgoing_notifications DROP CONSTRAINT IF EXISTS no_ai_prompt_snapshot;
ALTER TABLE public.outgoing_notifications ADD CONSTRAINT no_ai_prompt_snapshot
  CHECK (ai_prompt_snapshot IS NULL);
COMMENT ON COLUMN public.outgoing_notifications.ai_prompt_snapshot IS
  '구버전 요청 호환용 빈 열. AI 입력 원문은 저장하지 않는다.';
COMMENT ON COLUMN public.outgoing_notifications.ai_original_content IS
  '안내 본문과 별개로 저장한 생성 원본. 생성 후 30일 또는 회원 탈퇴 시 파기한다.';

-- 호출 결과 기록은 생성 후 수정할 필요가 없으며, 단말이 생성 시간을 미래로 미룰 수 없다.
REVOKE UPDATE, DELETE ON public.ai_call_logs FROM PUBLIC, anon, authenticated;
CREATE OR REPLACE FUNCTION private.guard_ai_call_log() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
BEGIN
  NEW.created_at := least(NEW.created_at,statement_timestamp());
  -- 이전 함수가 예외 본문을 보내더라도 호출 이력에는 짧은 상태 코드만 허용한다.
  IF NEW.error IS NOT NULL AND NEW.error !~ '^[a-z][a-z0-9_]{0,63}$' THEN
    NEW.error := 'unclassified_error';
  END IF;
  IF NEW.member_id IS NOT NULL THEN
    -- 담당 범위를 벗어난 요청을 통해 회원의 존재나 탈퇴 여부를 추측할 수 없어야 한다.
    IF auth.uid() IS NOT NULL AND NOT public.is_member_of_trainer(NEW.member_id)
      AND NOT EXISTS (
        SELECT 1 FROM public.member_profiles m WHERE m.id=NEW.member_id
          AND coalesce(m.assigned_trainer_id,m.created_by_trainer_id)=auth.uid()
      ) THEN RETURN NULL; END IF;
    PERFORM 1 FROM public.member_profiles m
      WHERE m.id=NEW.member_id AND m.deleted_at IS NULL FOR SHARE;
    IF NOT FOUND THEN RETURN NULL; END IF;
  END IF;
  RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION private.guard_ai_call_log() FROM PUBLIC, anon, authenticated;
DROP TRIGGER IF EXISTS guard_ai_call_log ON public.ai_call_logs;
CREATE TRIGGER guard_ai_call_log BEFORE INSERT ON public.ai_call_logs
  FOR EACH ROW EXECUTE FUNCTION private.guard_ai_call_log();

-- 단순히 담당자가 목록에서 숨기는 것과 탈퇴로 계정 연결을 해제하는 것을 구분한다.
CREATE OR REPLACE FUNCTION private.purge_departed_member_ai() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
BEGIN
  UPDATE public.outgoing_notifications SET ai_original_content=NULL
    WHERE target_member_id=OLD.id AND ai_original_content IS NOT NULL;
  DELETE FROM public.ai_call_logs WHERE member_id=OLD.id;
  RETURN NULL;
END;
$$;
REVOKE ALL ON FUNCTION private.purge_departed_member_ai() FROM PUBLIC, anon, authenticated;
DROP TRIGGER IF EXISTS purge_departed_member_ai ON public.member_profiles;
CREATE TRIGGER purge_departed_member_ai AFTER UPDATE OF user_id,deleted_at ON public.member_profiles
  FOR EACH ROW WHEN (OLD.user_id IS NOT NULL AND NEW.user_id IS NULL AND NEW.deleted_at IS NOT NULL)
  EXECUTE FUNCTION private.purge_departed_member_ai();

CREATE INDEX IF NOT EXISTS ai_original_expiry ON public.outgoing_notifications(created_at)
  WHERE ai_original_content IS NOT NULL;
CREATE INDEX IF NOT EXISTS ai_log_expiry ON public.ai_call_logs(created_at);
CREATE INDEX IF NOT EXISTS ai_log_member ON public.ai_call_logs(member_id);

-- 일반 계정에는 실행권을 주지 않는다. 시각을 매개변수로 받지 않아 미래 기록을 지울 수 없다.
CREATE OR REPLACE FUNCTION private.purge_expired_ai_records() RETURNS void
LANGUAGE plpgsql SECURITY INVOKER SET search_path = '' SET lock_timeout = '5s' AS $$
DECLARE
  cutoff timestamptz := statement_timestamp() - interval '720 hours';
BEGIN
  UPDATE public.outgoing_notifications SET ai_original_content=NULL
    WHERE ai_original_content IS NOT NULL AND created_at<=cutoff;
  DELETE FROM public.ai_call_logs WHERE created_at<=cutoff;
END;
$$;
REVOKE ALL ON FUNCTION private.purge_expired_ai_records() FROM PUBLIC, anon, authenticated, service_role;

-- 첫 실행은 기존 만료분까지 같은 트랜잭션에서 처리한다. 이름이 같은 예약은 한 개로 유지한다.
SELECT private.purge_expired_ai_records();
SELECT cron.schedule('purge-expired-ai-records','*/5 * * * *','SELECT private.purge_expired_ai_records();');

NOTIFY pgrst, 'reload schema';
COMMIT;
