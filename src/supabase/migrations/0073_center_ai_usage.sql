-- 공용 무료 한도와 센터 실적은 구분한다. 집계에는 개인 식별자나 생성 본문을 남기지 않는다.
BEGIN;
SET LOCAL lock_timeout = '5s';

CREATE TABLE private.center_ai_daily (
  center_id uuid NOT NULL REFERENCES public.centers(id) ON DELETE CASCADE,
  day date NOT NULL,
  feature text NOT NULL CHECK (feature IN ('message','memo','renewal','coaching')),
  calls integer NOT NULL DEFAULT 0,
  generated integer NOT NULL DEFAULT 0,
  daily_fallback integer NOT NULL DEFAULT 0,
  temporary_fallback integer NOT NULL DEFAULT 0,
  provider_fallback integer NOT NULL DEFAULT 0,
  PRIMARY KEY (center_id,day,feature)
);
REVOKE ALL ON private.center_ai_daily FROM PUBLIC,anon,authenticated;

-- 기존 로그는 탈퇴, 만료, 권한 변경에 따라 빠지므로 과거 0건과 미측정 기간을 구별한다.
ALTER TABLE private.ai_budget ADD COLUMN tracking_started_on date NOT NULL
  DEFAULT (now() AT TIME ZONE 'Asia/Seoul')::date;
-- 잠깐 유지하는 중복 방지 행에 요청 당시 소속과 집계일을 고정한다.
-- 자정에 걸치거나 담당자가 바뀌어도 호출 수와 결과가 다른 날짜나 센터로 갈라지지 않는다.
ALTER TABLE private.ai_request_guard
  ADD COLUMN usage_center uuid,
  ADD COLUMN usage_day date,
  ADD COLUMN usage_feature text,
  ADD COLUMN usage_fallback text;

-- 기존 선점 함수를 그대로 사용하므로 구버전 함수도 교체 중에 한도를 함께 쓴다.
CREATE FUNCTION public.reserve_center_ai_generation(p_key text,p_member uuid,p_trainer uuid,p_feature text)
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
  reservation := public.reserve_ai_generation(p_key,p_member,p_trainer,p_feature='memo');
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
  IF reason IS NULL THEN
    INSERT INTO private.center_ai_daily AS counts(center_id,day,feature,calls)
      VALUES(center,usage_date,p_feature,1)
      ON CONFLICT (center_id,day,feature) DO UPDATE SET calls=counts.calls+1;
  END IF;
  RETURN reservation;
END;
$$;

-- 서비스 함수가 처음으로 저장 성공을 알린 시점만 센다. 앱에서 추가한 로그, 직접 작성,
-- 자동 예약 문구, 중복 재사용, 저장 실패, 검수 후 수정과 발송은 실적을 늘리지 않는다.
CREATE FUNCTION private.record_ai_draft_usage() RETURNS trigger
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
      daily_fallback,temporary_fallback,provider_fallback)
    VALUES (NEW.usage_center,NEW.usage_day,NEW.usage_feature,
      (NOT basic)::int, CASE WHEN basic AND reason='daily' THEN 1 ELSE 0 END,
      CASE WHEN basic AND reason='temporary' THEN 1 ELSE 0 END,
      (basic AND reason IS NULL)::int)
    ON CONFLICT (center_id,day,feature) DO UPDATE SET
      generated=counts.generated+excluded.generated,
      daily_fallback=counts.daily_fallback+excluded.daily_fallback,
      temporary_fallback=counts.temporary_fallback+excluded.temporary_fallback,
      provider_fallback=counts.provider_fallback+excluded.provider_fallback;
  RETURN NULL;
END;
$$;
CREATE TRIGGER record_ai_draft_usage AFTER UPDATE OF result_id ON private.ai_request_guard
  FOR EACH ROW WHEN (OLD.result_id IS NULL AND NEW.result_id IS NOT NULL AND NEW.usage_center IS NOT NULL)
  EXECUTE FUNCTION private.record_ai_draft_usage();

-- 클라이언트가 임의로 센터를 지정할 수 없게 로그인한 관리자 소속을 다시 확인한다.
CREATE FUNCTION public.center_ai_usage(p_start date DEFAULT NULL) RETURNS jsonb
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
        'temporary_fallback',d.temporary_fallback,'provider_fallback',d.provider_fallback)
        ORDER BY d.day,d.feature)
        FROM private.center_ai_daily d WHERE d.center_id=center
          AND d.day BETWEEN greatest(first_day,tracking_start) AND least(first_day+6,today)
    ),'[]'::jsonb));
END;
$$;
REVOKE ALL ON FUNCTION public.reserve_center_ai_generation(text,uuid,uuid,text),
  private.record_ai_draft_usage(), public.center_ai_usage(date) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.reserve_center_ai_generation(text,uuid,uuid,text) TO service_role;
GRANT EXECUTE ON FUNCTION public.center_ai_usage(date) TO authenticated;

-- 화면과 파일에서 조회하는 한국 날짜 30일만 보관한다. 조회 경계는 정리 작업과 별도로 적용한다.
SELECT cron.schedule('gyman-center-ai-daily-cleanup','5 15 * * *',$$
  DELETE FROM private.center_ai_daily WHERE day<(now() AT TIME ZONE 'Asia/Seoul')::date-29;
$$);
COMMIT;
