-- 같은 프로젝트의 네 기능과 모든 트레이너가 하나의 무료 한도를 쓴다.
BEGIN;
SET LOCAL lock_timeout = '5s';

-- 기본 문구로 만든 메모도 검수 전에는 확정할 수 없도록 기존 초안 단계를 유지한다.
ALTER TABLE public.member_notes ADD COLUMN is_template boolean NOT NULL DEFAULT false;

-- 자동 예약 작업은 DB 안에서 즉시 조립한다. 외부 함수에서 조립한 기본 안내는
-- AI와 똑같이 예약 시각을 대조해 오래된 내용이 저장되지 않게 한다.
CREATE OR REPLACE FUNCTION private.verify_notice_schedule()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
BEGIN
  IF NEW.trigger_type='pre_session' AND (NEW.ai_generated OR NEW.source_scheduled_at IS NOT NULL) AND NOT EXISTS (
    SELECT 1 FROM public.sessions WHERE id=NEW.source_session_id AND scheduled_at=NEW.source_scheduled_at
  ) THEN
    RAISE SQLSTATE 'PT409' USING MESSAGE='예약 시각이 변경되어 다시 확인해야 합니다.';
  END IF;
  -- 검증에만 쓰는 값이므로 발송 기록에는 별도 사본을 남기지 않는다.
  NEW.source_scheduled_at := NULL;
  RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION private.verify_notice_schedule() FROM PUBLIC,anon,authenticated;

-- 호출 이력이 파기되거나 사용자가 탈퇴해도 실제로 쓴 한도가 되살아나지 않아야 한다.
-- 발신 시각만 남기고 회원, 결과물, 호출 로그와 연결하지 않는다.
CREATE TABLE private.ai_budget (
  singleton boolean PRIMARY KEY DEFAULT true CHECK (singleton),
  daily_limit integer NOT NULL CHECK (daily_limit > 0),
  minute_limit integer NOT NULL CHECK (minute_limit > 0),
  blocked_until timestamptz
);
INSERT INTO private.ai_budget(daily_limit,minute_limit) VALUES (20,5);
CREATE TABLE private.ai_attempts (requested_at timestamptz NOT NULL);
-- 전환 당일 기존 성공 및 모델 요청 실패를 한 번만 반영한다.
INSERT INTO private.ai_attempts
  SELECT created_at FROM public.ai_call_logs
  WHERE created_at BETWEEN now() - interval '25 hours' AND now()
    AND (status='success' OR error LIKE 'gemini_%' OR error='insert_failed');

-- 같은 요청을 잠시 구분하는 서명만 보관한다. 원문과 생성 결과는 복사하지 않는다.
CREATE TABLE private.ai_request_guard (
  request_key text PRIMARY KEY CHECK (length(request_key)=64),
  member_id uuid NOT NULL REFERENCES public.member_profiles(id) ON DELETE CASCADE,
  trainer_id uuid NOT NULL REFERENCES public.trainer_profiles(user_id) ON DELETE CASCADE,
  lease uuid UNIQUE NOT NULL DEFAULT gen_random_uuid(),
  expires_at timestamptz NOT NULL,
  result_id uuid
);
REVOKE ALL ON private.ai_budget,private.ai_attempts,private.ai_request_guard FROM PUBLIC,anon,authenticated;

CREATE FUNCTION private.ai_capacity(p_now timestamptz) RETURNS jsonb
LANGUAGE sql STABLE SET search_path = '' AS $$
  -- 태평양 자정 사이가 23시간 또는 25시간인 날도 있으므로 현지 날짜로 경계를 구한다.
  WITH day AS (
    SELECT (p_now AT TIME ZONE 'America/Los_Angeles')::date AS d
  ), usage AS (
    SELECT count(*) FILTER (WHERE requested_at >= (d::timestamp AT TIME ZONE 'America/Los_Angeles')) AS used,
      count(*) FILTER (WHERE requested_at > p_now - interval '1 minute') AS recent,
      min(requested_at) FILTER (WHERE requested_at > p_now - interval '1 minute') AS oldest
    FROM private.ai_attempts CROSS JOIN day
  )
  SELECT jsonb_build_object(
    'limit', daily_limit,
    'remaining', CASE WHEN blocked_until >= (d+1)::timestamp AT TIME ZONE 'America/Los_Angeles' THEN 0 ELSE greatest(0,daily_limit-used) END,
    'resetsAt', (d+1)::timestamp AT TIME ZONE 'America/Los_Angeles',
    'retryAt', greatest(
      CASE WHEN recent >= minute_limit THEN oldest + interval '1 minute' END,
      CASE WHEN blocked_until > p_now THEN blocked_until END
    )
  ) FROM private.ai_budget CROSS JOIN usage CROSS JOIN day;
$$;

CREATE FUNCTION public.ai_quota_status() RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM public.trainer_profiles WHERE user_id=auth.uid() AND deleted_at IS NULL)
    THEN RAISE SQLSTATE '42501' USING MESSAGE='활성 트레이너만 조회할 수 있습니다.'; END IF;
  RETURN private.ai_capacity(clock_timestamp());
END;
$$;

CREATE FUNCTION public.reserve_ai_generation(p_key text, p_member uuid, p_trainer uuid, p_memo boolean)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE
  current_time_utc timestamptz;
  quota jsonb;
  previous private.ai_request_guard%ROWTYPE;
  token uuid;
  reason text;
BEGIN
  -- 탈퇴와 경합할 때 탈퇴 직후에 새 임시 서명이 남지 않게 한다.
  PERFORM 1 FROM public.member_profiles WHERE id=p_member AND deleted_at IS NULL FOR SHARE;
  IF NOT FOUND THEN RAISE SQLSTATE 'PT409' USING MESSAGE='회원 상태가 변경되었습니다.'; END IF;
  -- 한도 확인과 선점을 한 트랜잭션에서 끝낸다. 외부 통신 중에는 잠금을 잡지 않는다.
  PERFORM 1 FROM private.ai_budget FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'AI 한도 설정이 없습니다.'; END IF;
  current_time_utc := clock_timestamp();
  SELECT * INTO previous FROM private.ai_request_guard WHERE request_key=p_key FOR UPDATE;
  IF FOUND AND previous.expires_at > current_time_utc THEN
    IF previous.result_id IS NULL THEN RETURN jsonb_build_object('state','busy'); END IF;
    -- 취소, 발송, 삭제, 확정한 초안은 다시 열지 않는다.
    IF (p_memo AND EXISTS (SELECT 1 FROM public.member_notes
        WHERE id=previous.result_id AND trainer_id=p_trainer AND member_id=p_member AND source='ai_draft'))
      OR (NOT p_memo AND EXISTS (SELECT 1 FROM public.outgoing_notifications
        WHERE id=previous.result_id AND trainer_id=p_trainer AND target_member_id=p_member AND status='draft'))
    THEN RETURN jsonb_build_object('state','reuse','id',previous.result_id); END IF;
  END IF;
  DELETE FROM private.ai_request_guard WHERE request_key=p_key OR expires_at<=current_time_utc;
  INSERT INTO private.ai_request_guard(request_key,member_id,trainer_id,expires_at)
    VALUES (p_key,p_member,p_trainer,current_time_utc+interval '90 seconds') RETURNING lease INTO token;
  quota := private.ai_capacity(current_time_utc);
  IF (quota->>'remaining')::int=0 THEN reason := 'daily';
  ELSIF quota->>'retryAt' IS NOT NULL THEN reason := 'temporary';
  ELSE INSERT INTO private.ai_attempts VALUES (current_time_utc);
  END IF;
  RETURN jsonb_build_object('state','reserved','lease',token,'fallback',reason);
END;
$$;

-- 토큰이 일치해야 이전에 느리게 끝난 요청이 다음 요청의 잠금을 해제할 수 없다.
CREATE FUNCTION public.finish_ai_generation(p_lease uuid, p_result uuid, p_limit text)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE
  instant timestamptz := clock_timestamp();
BEGIN
  IF p_limit IS NOT NULL THEN
    UPDATE private.ai_budget SET blocked_until=greatest(blocked_until,
      CASE WHEN p_limit='daily' THEN (private.ai_capacity(instant)->>'resetsAt')::timestamptz
        ELSE instant+interval '1 minute' END) WHERE singleton;
    -- 429 확인 직후 다른 요청을 차단하고 기본 문구 저장이 끝날 때까지 선점은 유지한다.
    RETURN;
  END IF;
  IF p_result IS NULL THEN
    DELETE FROM private.ai_request_guard WHERE lease=p_lease;
  ELSE
    UPDATE private.ai_request_guard SET result_id=p_result, expires_at=instant+interval '1 minute'
      WHERE lease=p_lease;
  END IF;
END;
$$;

CREATE FUNCTION private.clear_ai_request_guard() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
BEGIN
  DELETE FROM private.ai_request_guard WHERE member_id=NEW.id;
  RETURN NULL;
END;
$$;
CREATE TRIGGER clear_ai_request_guard AFTER UPDATE OF deleted_at,user_id ON public.member_profiles
  FOR EACH ROW WHEN (NEW.deleted_at IS NOT NULL OR OLD.user_id IS DISTINCT FROM NEW.user_id)
  EXECUTE FUNCTION private.clear_ai_request_guard();

REVOKE ALL ON FUNCTION private.ai_capacity(timestamptz),private.clear_ai_request_guard(),
  public.reserve_ai_generation(text,uuid,uuid,boolean),public.finish_ai_generation(uuid,uuid,text),
  public.ai_quota_status() FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.ai_quota_status() TO authenticated;
GRANT EXECUTE ON FUNCTION public.reserve_ai_generation(text,uuid,uuid,boolean),
  public.finish_ai_generation(uuid,uuid,text) TO service_role;

SELECT cron.schedule('gyman-ai-quota-cleanup','*/5 * * * *',$$
  DELETE FROM private.ai_request_guard WHERE expires_at<=now();
  DELETE FROM private.ai_attempts WHERE requested_at<now()-interval '25 hours';
$$);
COMMIT;
