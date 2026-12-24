-- 센터 전용 접근 기록 설치 후 적용한다. 본문이나 서명 주소를 경보로 복사하지 않는다.
BEGIN;
CREATE INDEX IF NOT EXISTS staff_activity_window ON center_ops.staff_access(actor_id, action, recorded_at DESC);

CREATE OR REPLACE FUNCTION center_ops.observe_access() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE
  amount integer;
  category text;
  minimum integer;
  since_at timestamptz := clock_timestamp()-interval '5 minutes';
BEGIN
  -- 업무 종류별로 같은 회원을 여러 번 열었을 때와 많은 회원을 조회했을 때를 구분한다.
  IF NEW.action IN ('목록','상세') THEN
    category:='bulk_read';
    minimum:=50;
  ELSIF NEW.action='파일 링크' THEN
    category:='many_files';
    minimum:=20;
  ELSIF NEW.action='내보내기 요청' THEN
    category:='many_reports';
    minimum:=3;
  ELSE
    RETURN NEW;
  END IF;
  -- 서로 다른 요청이 동시에 임계값을 넘을 때도 같은 담당자·유형별로 순서대로 계산한다.
  PERFORM pg_advisory_xact_lock(hashtextextended(NEW.actor_id::text || category,0));
  IF EXISTS (SELECT FROM private.security_alerts WHERE actor_id=NEW.actor_id AND kind=category
      AND center_id IS NOT DISTINCT FROM NEW.center_id AND created_at>since_at) THEN RETURN NEW; END IF;
  IF category='bulk_read' THEN
    SELECT count(DISTINCT member_id) INTO amount FROM center_ops.staff_access
      WHERE actor_id=NEW.actor_id AND center_id IS NOT DISTINCT FROM NEW.center_id
        AND action IN ('목록','상세') AND recorded_at>since_at;
  ELSE
    SELECT count(*) INTO amount FROM center_ops.staff_access
      WHERE actor_id=NEW.actor_id AND center_id IS NOT DISTINCT FROM NEW.center_id
        AND action=NEW.action AND recorded_at>since_at;
  END IF;
  IF amount>=minimum THEN
    PERFORM private.raise_security_alert(NEW.actor_id,NEW.center_id,category,amount,interval '5 minutes');
  END IF;
  RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION center_ops.observe_access() FROM PUBLIC,anon,authenticated,service_role;
DROP TRIGGER IF EXISTS gyman_watch_activity ON center_ops.staff_access;
CREATE TRIGGER gyman_watch_activity AFTER INSERT ON center_ops.staff_access
  FOR EACH ROW EXECUTE FUNCTION center_ops.observe_access();

-- 외부 보관 작업은 별도의 읽기 역할에 이 함수만 위임한다. 행 추가 후에도 필드가 자동 확장되지 않게 고정한다.
CREATE OR REPLACE FUNCTION center_ops.export_access(p_from timestamptz)
RETURNS TABLE(event_id bigint,recorded_at timestamptz,actor_id uuid,center_id uuid,source_ip inet,
              action text,resource text,member_id uuid,record_id uuid,report_start date)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $$
  SELECT a.event_id,a.recorded_at,a.actor_id,a.center_id,a.source_ip,a.action,a.resource,
    a.member_id,a.record_id,a.report_start FROM center_ops.staff_access a
    WHERE a.recorded_at>=p_from ORDER BY a.event_id
$$;
REVOKE ALL ON FUNCTION center_ops.export_access(timestamptz) FROM PUBLIC,anon,authenticated,service_role;
COMMIT;
