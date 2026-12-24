-- 이상 징후는 확인 요청이다. 공동 네트워크나 정상적인 일괄 업무를 이유로 계정을 자동 정지하지 않는다.
BEGIN;
SET LOCAL lock_timeout='5s';

CREATE TABLE IF NOT EXISTS private.login_observations (
  actor_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  seen_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  device_key bytea NOT NULL
);
CREATE INDEX IF NOT EXISTS observations_actor ON private.login_observations(actor_id,seen_at DESC);
CREATE TABLE IF NOT EXISTS private.security_alerts (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  actor_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  center_id uuid,
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  kind text NOT NULL CHECK (kind IN ('new_device','rapid_login','bulk_read','many_files','many_reports')),
  quantity integer NOT NULL CHECK (quantity>0)
);
CREATE INDEX IF NOT EXISTS alerts_actor ON private.security_alerts(actor_id,kind,created_at DESC);
CREATE INDEX IF NOT EXISTS alerts_recent ON private.security_alerts(created_at DESC);
CREATE TABLE IF NOT EXISTS private.security_reviews (
  alert_id uuid NOT NULL REFERENCES private.security_alerts(id) ON DELETE CASCADE,
  reviewer uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  reviewed_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  PRIMARY KEY(alert_id,reviewer)
);
ALTER TABLE private.login_observations ENABLE ROW LEVEL SECURITY;
ALTER TABLE private.security_alerts ENABLE ROW LEVEL SECURITY;
ALTER TABLE private.security_reviews ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON private.login_observations,private.security_alerts,private.security_reviews
  FROM PUBLIC,anon,authenticated,service_role;

-- 동시에 발생한 같은 유형의 이벤트를 하나로 묶는다. 뒤늦은 점검도 당시 발생 시각을 유지한다.
CREATE OR REPLACE FUNCTION private.raise_security_alert(
  actor uuid, studio uuid, category text, amount integer, window_size interval
) RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
BEGIN
  PERFORM pg_advisory_xact_lock(hashtextextended(actor::text || category,0));
  IF NOT EXISTS(SELECT FROM private.security_alerts WHERE actor_id=actor AND kind=category
      AND center_id IS NOT DISTINCT FROM studio AND created_at>clock_timestamp()-window_size)
  THEN
    INSERT INTO private.security_alerts(actor_id,center_id,kind,quantity)
      VALUES(actor,studio,category,amount);
  END IF;
END;
$$;

-- 새 세션만 센다. 같은 세션의 토큰 갱신이나 탭 전환은 새 로그인이 아니다.
-- 원문 주소와 브라우저 정보는 별도 저장하지 않고 계정별 비교값만 사용한다.
CREATE OR REPLACE FUNCTION private.observe_login() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE
  fingerprint bytea;
  amount integer;
BEGIN
  fingerprint := sha256(convert_to(NEW.user_id::text || '|' ||
    private.device_title(NEW.user_agent) || '|' || coalesce(NEW.ip::text,''),'UTF8'));
  PERFORM pg_advisory_xact_lock(hashtextextended(NEW.user_id::text,1));
  IF EXISTS(SELECT FROM private.login_observations WHERE actor_id=NEW.user_id
      AND seen_at>now()-interval '30 days')
    AND NOT EXISTS(SELECT FROM private.login_observations WHERE actor_id=NEW.user_id
      AND device_key=fingerprint AND seen_at>now()-interval '30 days')
  THEN
    PERFORM private.raise_security_alert(NEW.user_id,NULL,'new_device',1,interval '5 minutes');
  END IF;
  INSERT INTO private.login_observations(actor_id,device_key) VALUES(NEW.user_id,fingerprint);
  SELECT count(*) INTO amount FROM private.login_observations
    WHERE actor_id=NEW.user_id AND seen_at>clock_timestamp()-interval '10 minutes';
  IF amount>=5 THEN
    PERFORM private.raise_security_alert(NEW.user_id,NULL,'rapid_login',amount,interval '10 minutes');
  END IF;
  RETURN NEW;
EXCEPTION WHEN OTHERS THEN
  -- 기록 장치가 중단돼도 모든 가입·로그인이 정지하지 않도록 원문 없는 운영 경고만 남긴다.
  RAISE WARNING 'gyman_login_monitor_failed %',SQLSTATE;
  RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION private.observe_login(),private.raise_security_alert(uuid,uuid,text,integer,interval)
  FROM PUBLIC,anon,authenticated,service_role;
DROP TRIGGER IF EXISTS gyman_login_event ON auth.sessions;
CREATE TRIGGER gyman_login_event AFTER INSERT ON auth.sessions FOR EACH ROW EXECUTE FUNCTION private.observe_login();

-- 개인 로그인은 본인과 운영자만, 센터 관리자는 자기 센터에서 발생한 업무 경보만 추가로 확인한다.
CREATE OR REPLACE FUNCTION private.can_review_alert(actor uuid,studio uuid) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $$
  SELECT actor=auth.uid() OR private.is_service_operator()
    OR (studio IS NOT NULL AND studio=public.current_admin_center_id())
$$;
REVOKE ALL ON FUNCTION private.can_review_alert(uuid,uuid) FROM PUBLIC,anon,authenticated;

CREATE OR REPLACE FUNCTION public.security_alert_inbox() RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $$
BEGIN
  IF NOT private.business_session() THEN RAISE insufficient_privilege; END IF;
  RETURN coalesce((
    SELECT jsonb_agg(item ORDER BY item.reviewed,item.created DESC)
    FROM (
      SELECT a.id,a.created_at AS created,a.kind,a.quantity,a.actor_id=auth.uid() AS own,
        CASE WHEN a.actor_id<>auth.uid() THEN left(a.actor_id::text,8) END AS reference,
        r.reviewed_at IS NOT NULL AS reviewed
      FROM private.security_alerts a LEFT JOIN private.security_reviews r
        ON r.alert_id=a.id AND r.reviewer=auth.uid()
      WHERE a.created_at>now()-interval '30 days' AND private.can_review_alert(a.actor_id,a.center_id)
      ORDER BY reviewed,created DESC LIMIT 100
    ) item
  ),'[]'::jsonb);
END;
$$;

-- 한 사람의 확인으로 다른 담당자의 알림이 사라지지 않도록 확인 상태는 계정별로 저장한다.
CREATE OR REPLACE FUNCTION public.review_security_alert(p_alert uuid) RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
BEGIN
  IF NOT private.business_session() THEN RAISE insufficient_privilege; END IF;
  INSERT INTO private.security_reviews(alert_id,reviewer)
    SELECT id,auth.uid() FROM private.security_alerts WHERE id=p_alert
      AND created_at>now()-interval '30 days' AND private.can_review_alert(actor_id,center_id)
    ON CONFLICT DO NOTHING;
  RETURN FOUND;
END;
$$;
REVOKE ALL ON FUNCTION public.security_alert_inbox(), public.review_security_alert(uuid)
  FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.security_alert_inbox(), public.review_security_alert(uuid) TO authenticated;

-- 기존 업무 접근 이력과 로그인 감지용 단기 자료의 보관 주기는 구분한다.
SELECT cron.schedule('gyman-security-expiry','27 * * * *',
  $job$DELETE FROM private.login_observations WHERE seen_at<=now()-interval '30 days';
       DELETE FROM private.security_alerts WHERE created_at<=now()-interval '30 days';$job$);
NOTIFY pgrst,'reload schema';
COMMIT;
