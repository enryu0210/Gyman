// 격리 시험 DB와 완전히 별개인 임시 PostgreSQL 프로세스를 띄운다. 실제 연결 설정은 사용하지 않는다.
const { execFileSync } = require('node:child_process');
const { readFileSync } = require('node:fs');
const { join } = require('node:path');
const assert = require('node:assert/strict');
const { copyAccess, sourceQuery, services } = require('./access_archive.cjs');

function docker(args, input) {
  try {
    return execFileSync('docker', args, { input, encoding: 'utf8', stdio: 'pipe', timeout: 60000 }).trim();
  } catch (e) {
    const cause = String(e.stderr).match(/permission denied to set role|permission denied for [a-z]+ [a-z_]+|permission denied|not found|not exist|not permitted|could not start|No space left|syntax error|기존 접근 기록과 일치하지 않습니다|보관된 접근 기록은 변경할 수 없습니다/i);
    throw new Error('보관 시험 오류 · ' + args[0] + ' · ' + (cause?.[0] || e.status));
  }
}

const db = process.argv[2];
function query(id, command, role) {
  const host = id === db ? [] : ['-h', '/tmp'];
  // 격리 원본에서 역할을 전환한 뒤의 쿼리는 업무명세 읽기 권한만 사용한다.
  const localOwner = id === db ? 'supabase_admin' : 'postgres';
  const setRole = role ? 'SET ROLE ' + role + ';\n' : '';
  return docker(['exec', '-i', id, 'psql', ...host, '-XqtA', '-v', 'ON_ERROR_STOP=1', '-U', localOwner, '-d', 'postgres'], setRole + command);
}

function check() {
  assert.throws(() => services({}));
  assert.throws(() => services({ GYMAN_AUDIT_SOURCE_SERVICE: 'same', GYMAN_AUDIT_ARCHIVE_SERVICE: 'same' }));
  if (!/^[a-f0-9]{64}$/.test(db) || db !== docker(['inspect', '--format', '{{.Id}}', 'supabase_db_gyman-webcheck']) ||
      docker(['inspect', '--format', '{{index .Config.Labels "com.supabase.cli.project"}}', db]) !== 'gyman-webcheck') {
    throw new Error('이번 실행에서 만든 시험 서버가 필요합니다.');
  }
  const image = docker(['inspect', '--format', '{{.Image}}', db]);
  const archive = docker(['run', '--rm', '-d', '--network', 'none', '--read-only',
    '--tmpfs', '/tmp:rw,mode=1777', '--tmpfs', '/archive:rw,size=256m,mode=0700,uid=100,gid=101',
    '--user', 'postgres', '--entrypoint', '/bin/sh', image, '-c', 'sleep 600']);
  if (!/^[a-f0-9]{64}$/.test(archive)) throw new Error('보관 서버 식별자 확인 실패');
  try {
    docker(['exec', archive, 'sh', '-ec', [
      'initdb -D /archive/data --no-locale -E UTF8 -U postgres -A trust >/dev/null',
      'pg_ctl -D /archive/data -l /tmp/log -w -t 30 -o "-c listen_addresses= -k /tmp -c shared_preload_libraries= -c ssl=off" start',
    ].join('\n')]);
    query(archive, readFileSync(join(__dirname, 'archive_schema.sql'), 'utf8'));
    const retention = readFileSync(join(__dirname, 'archive_retention.sql'), 'utf8');
    // 2년 전 경계, 기한 안쪽과 시각 누락을 실제 사본과 섞지 않고 검증한다.
    const sample = `BEGIN;
      INSERT INTO gyman_vault.events(event_id,payload)
      SELECT id,jsonb_build_object('event_id',id,'recorded_at',stamp)
      FROM (VALUES (1,now()-interval '2 years'),(2,now()-interval '1 year'),(3,NULL)) t(id,stamp);
    `;
    assert.equal(query(archive, sample + retention.replace('BEGIN READ ONLY;', '').replace('COMMIT;', 'ROLLBACK;')), '3|1|1');
    const read = (sql) => query(db, sql, 'gyman_audit_reader');
    const write = (sql) => query(archive, sql, 'gyman_audit_writer');
    const rows = read(sourceQuery).split('\n');
    assert.ok(rows.length > 1);
    assert.deepEqual(copyAccess(() => rows.slice(1).join('\n'), write), { total: rows.length - 1, added: rows.length - 1 });
    assert.deepEqual(copyAccess(read, write), { total: rows.length, added: 1 });
    assert.deepEqual(copyAccess(read, write), { total: rows.length, added: 0 });
    const changed = [...rows];
    changed[0] = JSON.stringify({ ...JSON.parse(rows[0]), resource: '불일치 시험' });
    for (const mismatch of [changed, rows.slice(1), [...rows, rows[0]]]) {
      assert.throws(() => copyAccess(() => mismatch.join('\n'), write), /기존 접근 기록과 일치/);
    }
    assert.throws(() => read('SELECT count(*) FROM center_ops.staff_access;'), /permission denied/);
    assert.throws(() => write('SELECT count(*) FROM gyman_vault.events;'), /permission denied/);
    assert.throws(() => write('DELETE FROM gyman_vault.events;'), /permission denied/);
    assert.throws(() => query(archive, 'TRUNCATE gyman_vault.events;'), /보관된 접근 기록/);
    assert.equal(query(archive, 'SELECT count(*) FROM gyman_vault.events;'), String(rows.length));
    assert.equal(query(archive, retention), rows.length + '|0|0');
    console.log('별도 보관 서버 대조', rows.length, '건 · 지연 도착, 재전송, 변경·유실·중복 거절 및 권한 구분 통과');
  } finally {
    docker(['stop', '-t', '1', archive]);
  }
}

try { check(); } catch (e) {
  console.error(e.message.startsWith('보관 시험 오류') ? e.message : '격리 보관소 검증 실패 · ' + e.name);
  process.exitCode = 1;
}
