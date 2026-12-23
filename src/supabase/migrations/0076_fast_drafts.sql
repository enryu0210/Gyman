-- 외부 입력이 동일한 일곱 가지 용도에서만 공통 문장을 재사용한다.
-- 회원별 초안과 검수 결과는 이 표에 쓰지 않는다. 키는 모델과 지시문으로만 만든다.
BEGIN;
SET LOCAL lock_timeout = '5s';

CREATE TABLE private.ai_phrases (
  phrase_key text PRIMARY KEY CHECK (phrase_key ~ '^[0-9a-f]{64}$'),
  phrase text NOT NULL CHECK (char_length(phrase) BETWEEN 1 AND 180),
  expires_at timestamptz NOT NULL
);
REVOKE ALL ON private.ai_phrases FROM PUBLIC,anon,authenticated;
SELECT cron.schedule('gyman-ai-phrase-cleanup','15 * * * *',$$
  DELETE FROM private.ai_phrases WHERE expires_at<=now();
$$);

ALTER TABLE private.ai_request_guard
  ADD COLUMN phrase_key text,
  ADD COLUMN cached boolean NOT NULL DEFAULT false,
  ADD COLUMN started_at timestamptz;
ALTER TABLE private.center_ai_daily
  ADD COLUMN cached integer NOT NULL DEFAULT 0,
  ADD COLUMN instant integer NOT NULL DEFAULT 0,
  ADD COLUMN timed_drafts integer NOT NULL DEFAULT 0,
  ADD COLUMN elapsed_ms bigint NOT NULL DEFAULT 0;

-- 구버전 호출도 같은 잠금과 한도를 쓴다. 동일 초안 재조회는 새 실적으로 세지 않는다.
CREATE FUNCTION private.reserve_draft(p_key text,p_member uuid,p_trainer uuid,
  p_memo boolean,p_phrase_key text,p_instant boolean)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE
  current_time_utc timestamptz;
  quota jsonb;
  previous private.ai_request_guard%ROWTYPE;
  token uuid;
  reason text;
  common_text text;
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
  ELSE
    -- 기존 한도 안내와 기본 문구 동작을 유지한다. 빠른 작성은 새 모델 요청을 절대 보내지 않는다.
    SELECT phrase INTO common_text FROM private.ai_phrases
      WHERE phrase_key=p_phrase_key AND expires_at>current_time_utc;
    IF common_text IS NULL THEN
      IF p_instant THEN reason := 'instant';
      ELSE INSERT INTO private.ai_attempts VALUES (current_time_utc);
      END IF;
    END IF;
  END IF;
  UPDATE private.ai_request_guard SET started_at=current_time_utc,cached=common_text IS NOT NULL,
    phrase_key=CASE WHEN reason IS NULL AND common_text IS NULL THEN p_phrase_key END
    WHERE lease=token;
  RETURN jsonb_build_object('state','reserved','lease',token,'fallback',reason,'phrase',common_text);
END;
$$;

CREATE OR REPLACE FUNCTION public.reserve_ai_generation(p_key text,p_member uuid,p_trainer uuid,p_memo boolean)
RETURNS jsonb LANGUAGE sql SECURITY DEFINER SET search_path='' AS $$
  SELECT private.reserve_draft(p_key,p_member,p_trainer,p_memo,NULL,false) - 'phrase';
$$;

CREATE FUNCTION public.reserve_draft_generation(p_key text,p_member uuid,p_trainer uuid,
  p_feature text,p_phrase_key text,p_instant boolean)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE
  reservation jsonb;
  center uuid;
  usage_date date;
  reason text;
BEGIN
  IF p_feature IS NULL OR p_feature NOT IN ('message','memo','renewal','coaching') THEN
    RAISE SQLSTATE '22023' USING MESSAGE='초안 종류를 확인해 주세요.';
  END IF;
  reservation := private.reserve_draft(p_key,p_member,p_trainer,p_feature='memo',p_phrase_key,p_instant);
  IF reservation->>'state'<>'reserved' THEN RETURN reservation; END IF;

  SELECT t.center_id INTO center FROM public.trainer_profiles t
    JOIN public.centers c ON c.id=t.center_id AND c.deleted_at IS NULL
    WHERE t.user_id=p_trainer AND t.deleted_at IS NULL;
  -- 개인 트레이너 요청은 공용 한도에만 반영하고 특정 센터에 귀속하지 않는다.
  IF center IS NULL THEN RETURN reservation; END IF;
  usage_date := (clock_timestamp() AT TIME ZONE 'Asia/Seoul')::date;
  reason := reservation->>'fallback';
  UPDATE private.ai_request_guard SET usage_center=center, usage_day=usage_date,
    usage_feature=p_feature, usage_fallback=reason WHERE lease=(reservation->>'lease')::uuid;

  -- 제공자 차단과 전송 실패도 한 번의 호출 시도다. 내부 한도 때문에 멈춘 요청은 제외한다.
  IF reason IS NULL AND reservation->>'phrase' IS NULL THEN
    INSERT INTO private.center_ai_daily AS counts(center_id,day,feature,calls)
      VALUES(center,usage_date,p_feature,1)
      ON CONFLICT (center_id,day,feature) DO UPDATE SET calls=counts.calls+1;
  END IF;
  RETURN reservation;
END;
$$;

CREATE OR REPLACE FUNCTION public.reserve_center_ai_generation(
  p_key text,p_member uuid,p_trainer uuid,p_feature text)
RETURNS jsonb LANGUAGE sql SECURITY DEFINER SET search_path='' AS $$
  SELECT public.reserve_draft_generation(p_key,p_member,p_trainer,p_feature,NULL,false) - 'phrase';
$$;

-- 앱에서 수정한 본문이 들어올 경로를 열지 않는다. 시간 안에 성공한 최초의 모델 응답만 기록한다.
CREATE FUNCTION public.finish_draft_generation(p_lease uuid,p_result uuid,p_limit text,p_phrase text)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE
  target text;
BEGIN
  IF p_result IS NOT NULL AND p_limit IS NULL AND char_length(p_phrase) BETWEEN 1 AND 180
      AND p_phrase ~ '[가-힣]' AND p_phrase !~ '[[:digit:]@<>/:[:cntrl:]]' THEN
    SELECT phrase_key INTO target FROM private.ai_request_guard
      WHERE lease=p_lease AND result_id IS NULL AND expires_at>clock_timestamp() FOR UPDATE;
    IF target IS NOT NULL THEN
      INSERT INTO private.ai_phrases AS existing(phrase_key,phrase,expires_at)
        VALUES(target,p_phrase,clock_timestamp()+interval '24 hours')
        ON CONFLICT (phrase_key) DO UPDATE SET phrase=excluded.phrase,expires_at=excluded.expires_at
          WHERE existing.expires_at<=clock_timestamp();
    END IF;
  END IF;
  PERFORM public.finish_ai_generation(p_lease,p_result,p_limit);
END;
$$;

-- 서비스 함수가 처음으로 저장 성공을 알린 시점만 센다. 앱에서 추가한 로그, 직접 작성,
-- 자동 예약 문구, 중복 재사용, 저장 실패, 검수 후 수정과 발송은 실적을 늘리지 않는다.
CREATE OR REPLACE FUNCTION private.record_ai_draft_usage() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE
  basic boolean;
  reason text := NEW.usage_fallback;
BEGIN
  IF NEW.usage_feature='memo' THEN
    SELECT is_template INTO basic FROM public.member_notes
      WHERE id=NEW.result_id AND trainer_id=NEW.trainer_id AND member_id=NEW.member_id;
  ELSE
    SELECT NOT ai_generated INTO basic FROM public.outgoing_notifications
      WHERE id=NEW.result_id AND trainer_id=NEW.trainer_id AND target_member_id=NEW.member_id;
  END IF;
  IF basic IS NULL THEN RETURN NULL; END IF;
  -- 선점 때 한도가 남았지만 기본 문구로 저장된 경우는 Gemini의 429 응답이다.
  INSERT INTO private.center_ai_daily AS counts(center_id,day,feature,generated,
      daily_fallback,temporary_fallback,provider_fallback,cached,instant,timed_drafts,elapsed_ms)
    VALUES (NEW.usage_center,NEW.usage_day,NEW.usage_feature,
      (NOT basic)::int, CASE WHEN basic AND reason='daily' THEN 1 ELSE 0 END,
      CASE WHEN basic AND reason='temporary' THEN 1 ELSE 0 END,
      (basic AND reason IS NULL)::int, (NOT basic AND NEW.cached)::int,
      CASE WHEN basic AND reason='instant' THEN 1 ELSE 0 END,
      -- 저장 성공 건에만 선점에서 저장 확인까지 걸린 시간을 더한다. 과거 자료는 평균에서 뺀다.
      (NEW.started_at IS NOT NULL)::int,
      greatest(0,round(extract(epoch FROM clock_timestamp()-NEW.started_at)*1000))::bigint)
    ON CONFLICT (center_id,day,feature) DO UPDATE SET
      generated=counts.generated+excluded.generated,
      daily_fallback=counts.daily_fallback+excluded.daily_fallback,
      temporary_fallback=counts.temporary_fallback+excluded.temporary_fallback,
      provider_fallback=counts.provider_fallback+excluded.provider_fallback,
      cached=counts.cached+excluded.cached,instant=counts.instant+excluded.instant,
      timed_drafts=counts.timed_drafts+excluded.timed_drafts,elapsed_ms=counts.elapsed_ms+excluded.elapsed_ms;
  RETURN NULL;
END;
$$;
-- 클라이언트가 임의로 센터를 지정할 수 없게 로그인한 관리자 소속을 다시 확인한다.
CREATE OR REPLACE FUNCTION public.center_ai_usage(p_start date DEFAULT NULL) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $$
DECLARE
  center uuid := public.current_admin_center_id();
  today date := (statement_timestamp() AT TIME ZONE 'Asia/Seoul')::date;
  first_day date := coalesce(p_start,today-6);
  tracking_start date;
BEGIN
  PERFORM private.require_center_manager(center);
  IF first_day NOT BETWEEN today-29 AND today THEN
    RAISE SQLSTATE '22023' USING MESSAGE='최근 30일 내의 시작일을 선택해 주세요.';
  END IF;
  SELECT tracking_started_on INTO STRICT tracking_start FROM private.ai_budget;
  RETURN jsonb_build_object('center_id',center,'today',today,'start',first_day,
    'tracking_start',tracking_start,'rows',coalesce((
      SELECT jsonb_agg(jsonb_build_object('day',d.day,'feature',d.feature,
        'calls',d.calls,'generated',d.generated,'daily_fallback',d.daily_fallback,
        'temporary_fallback',d.temporary_fallback,'provider_fallback',d.provider_fallback,
        'cached',d.cached,'instant',d.instant,'timed_drafts',d.timed_drafts,'elapsed_ms',d.elapsed_ms)
        ORDER BY d.day,d.feature)
        FROM private.center_ai_daily d WHERE d.center_id=center
          AND d.day BETWEEN greatest(first_day,tracking_start) AND least(first_day+6,today)
    ),'[]'::jsonb));
END;
$$;
REVOKE ALL ON FUNCTION private.reserve_draft(text,uuid,uuid,boolean,text,boolean),
  public.reserve_draft_generation(text,uuid,uuid,text,text,boolean),
  public.finish_draft_generation(uuid,uuid,text,text) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.reserve_draft_generation(text,uuid,uuid,text,text,boolean),
  public.finish_draft_generation(uuid,uuid,text,text) TO service_role;
NOTIFY pgrst,'reload schema';
COMMIT;
