-- 발송과 함께 회원에게 열리는 행에는 검수 과정에서 제외한 내용과 생성 근거도 있다.
-- 두 열은 서버 감사용으로만 보존하고 앱에서는 검수·발송·읽음에 필요한 열만 읽는다.
BEGIN;
SET LOCAL lock_timeout = '5s';

REVOKE SELECT ON public.outgoing_notifications FROM PUBLIC, anon, authenticated;
REVOKE SELECT (ai_prompt_snapshot, ai_original_content)
  ON public.outgoing_notifications FROM PUBLIC, anon, authenticated;
GRANT SELECT (id, trainer_id, target_member_id, source_session_id, trigger_type,
              content, status, ai_generated, scheduled_for, approved_at, sent_at,
              send_channel, created_at, updated_at, read_at, replaced_on_handover)
  ON public.outgoing_notifications TO authenticated;

COMMIT;
