-- 센터 업무 서버에서 한 번 설치한다. 보관 서버의 자격 증명은 이 DB에 넣지 않는다.
BEGIN;
DO $$
BEGIN
  IF to_regnamespace('gyman_vault') IS NOT NULL THEN
    RAISE EXCEPTION '보관 서버에는 업무 읽기 역할을 설치할 수 없습니다.';
  END IF;
END;
$$;
CREATE ROLE gyman_audit_reader NOLOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION NOBYPASSRLS;
GRANT USAGE ON SCHEMA center_ops TO gyman_audit_reader;
GRANT EXECUTE ON FUNCTION center_ops.export_access(timestamptz) TO gyman_audit_reader;
COMMIT;
