// 두 DB 사이의 연결 정보는 실행 호스트에만 둔다. 오류 객체와 원문 행은 출력하지 않는다.
const { execFileSync } = require('node:child_process');
const { publish } = require('./archive_health.cjs');

const sourceQuery = [
  'BEGIN READ ONLY;',
  "SET LOCAL timezone='UTC';",
  "SELECT to_jsonb(e)::text FROM center_ops.export_access('-infinity'::timestamptz) e;",
  'COMMIT;',
].join('\n');

// JSON을 SQL이나 콘솔 명령으로 해석하지 않도록 COPY로만 전달한다.
// 큰 일련번호가 반올림되지 않게 원래 문자열을 다시 직렬화하지 않는다.
function prepareBatch(source) {
  const rows = source.trim() ? source.trim().split(/\r?\n/) : [];
  const encoded = rows.map((line) => {
    const row = JSON.parse(line);
    if (!row.actor_id || !row.recorded_at || !row.action || !row.event_id) {
      throw new Error('보관할 자료의 형식을 확인하세요.');
    }
    return Buffer.from(line, 'utf8').toString('base64');
  });
  const command = [
    'BEGIN;',
    "SET LOCAL search_path='pg_catalog';",
    'CREATE TEMP TABLE incoming (entry text NOT NULL) ON COMMIT DROP;',
    'COPY pg_temp.incoming(entry) FROM STDIN;',
    ...encoded,
    '\\.',
    "SELECT gyman_vault.store_snapshot(coalesce(jsonb_agg(convert_from(decode(entry,'base64'),'UTF8')::jsonb),'[]'::jsonb)) FROM pg_temp.incoming;",
    'COMMIT;',
  ].join('\n') + '\n';
  return { command, total: rows.length };
}

function copyAccess(read, write) {
  const { command, total } = prepareBatch(read(sourceQuery));
  const result = write(command).trim();
  if (!/^\d+$/.test(result) || Number(result) > total) throw new Error('보관 건수 확인 필요');
  return { total, added: Number(result) };
}

function services(env) {
  const source = env.GYMAN_AUDIT_SOURCE_SERVICE;
  const target = env.GYMAN_AUDIT_ARCHIVE_SERVICE;
  if (source === target || ![source, target].every((s) => typeof s === 'string' && /^[a-zA-Z0-9_-]{1,64}$/.test(s))) {
    throw new Error('서로 다른 두 DB 서비스 설정이 필요합니다.');
  }
  return [source, target];
}

function connection(name) {
  return (input) => execFileSync('psql', [
    '-XqtA', '-w', '-v', 'ON_ERROR_STOP=1',
    '--dbname=service=' + name + ' sslmode=verify-full connect_timeout=10',
  ], {
    encoding: 'utf8', stdio: 'pipe', input, timeout: 90000, maxBuffer: 64 * 1024 * 1024,
    env: { ...process.env, PGCLIENTENCODING: 'UTF8', PGOPTIONS: '-c statement_timeout=75000' },
  });
}

function run(watch) {
  try {
    const [source, target] = services(process.env);
    const { total, added } = copyAccess(connection(source), connection(target));
    console.log(new Date().toISOString(), '접근 기록 대조 통과', total, '신규', added);
    process.exitCode = 0;
  } catch {
    console.error(new Date().toISOString(), '보관 실패 · 연결, 용량 및 기존 이력 일치 여부를 확인하세요.');
    process.exitCode = 1;
  }
  // 기존 일회성 실행과 호환되도록 감시 경로를 설정한 호스트에서만 기록한다.
  const statusFile = process.env.GYMAN_AUDIT_STATUS_FILE;
  if (statusFile) {
    try {
      publish(statusFile, process.exitCode === 0);
    } catch {
      console.error('보관 상태 기록 실패 · 경로와 쓰기 권한을 확인하세요.');
      process.exitCode = 1;
    }
  }
  // 겹쳐 실행되는 작업이 없도록 앞선 대조가 끝난 뒤 재시도한다.
  if (watch) setTimeout(() => run(true), 60000);
}

if (require.main === module) run(process.argv.includes('--watch'));
module.exports = { copyAccess, sourceQuery, services };
