-- 별도 PostgreSQL 서버의 빈 전용 DB에 한 번 설치한다. 업무 계정에는 보관 DB 접근을 주지 않는다.
BEGIN;
DO $$
BEGIN
  IF to_regnamespace('center_ops') IS NOT NULL THEN
    RAISE EXCEPTION '업무 DB에는 보관소를 설치할 수 없습니다.';
  END IF;
END;
$$;
CREATE ROLE gyman_audit_writer NOLOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION NOBYPASSRLS;
CREATE SCHEMA gyman_vault;
REVOKE ALL ON SCHEMA gyman_vault FROM PUBLIC;
CREATE TABLE gyman_vault.events (
  event_id bigint PRIMARY KEY,
  received_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  payload jsonb NOT NULL CHECK(jsonb_typeof(payload)='object' AND payload ? 'event_id'
    AND (payload->>'event_id')::bigint=event_id)
);
REVOKE ALL ON gyman_vault.events FROM PUBLIC,gyman_audit_writer;

-- 중복 전송은 허용하되 기존 기록의 수정·삭제와 일괄 비우기는 차단한다.
CREATE FUNCTION gyman_vault.preserve() RETURNS trigger
LANGUAGE plpgsql SET search_path='' AS $$
BEGIN
  RAISE EXCEPTION '보관된 접근 기록은 변경할 수 없습니다.';
END;
$$;
REVOKE ALL ON FUNCTION gyman_vault.preserve() FROM PUBLIC;
CREATE TRIGGER preserve_history BEFORE UPDATE OR DELETE OR TRUNCATE ON gyman_vault.events
  FOR EACH STATEMENT EXECUTE FUNCTION gyman_vault.preserve();

-- 단순히 마지막 번호만 기억하면 나중에 커밋된 작은 번호를 놓친다.
-- 원본 전체를 한 시점에 읽어, 기존 행이 사라지거나 바뀌었다면 새 행까지 함께 되돌린다.
CREATE FUNCTION gyman_vault.store_snapshot(items jsonb) RETURNS bigint
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE
  added bigint;
BEGIN
  PERFORM pg_advisory_xact_lock(83274625);
  IF items IS NULL OR jsonb_typeof(items)<>'array' THEN RAISE EXCEPTION '목록 형식 확인 필요'; END IF;
  INSERT INTO gyman_vault.events(event_id,payload)
    SELECT (item->>'event_id')::bigint,item FROM jsonb_array_elements(items) AS item
    ON CONFLICT DO NOTHING;
  GET DIAGNOSTICS added=ROW_COUNT;
  IF (SELECT count(*) FROM gyman_vault.events)<>jsonb_array_length(items)
    OR (SELECT count(DISTINCT item->>'event_id') FROM jsonb_array_elements(items) AS item)<>jsonb_array_length(items)
    OR EXISTS(SELECT FROM jsonb_array_elements(items) AS item
        LEFT JOIN gyman_vault.events e ON e.event_id=(item->>'event_id')::bigint
        WHERE e.payload IS DISTINCT FROM item)
    THEN RAISE EXCEPTION '기존 접근 기록과 일치하지 않습니다.'; END IF;
  RETURN added;
END;
$$;
REVOKE ALL ON FUNCTION gyman_vault.store_snapshot(jsonb) FROM PUBLIC;
GRANT USAGE ON SCHEMA gyman_vault TO gyman_audit_writer;
GRANT EXECUTE ON FUNCTION gyman_vault.store_snapshot(jsonb) TO gyman_audit_writer;
COMMIT;
