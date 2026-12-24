// 이번 실행에서 만든 로컬 시험 볼륨만 닫고 복원한다. 외부 PostgreSQL 연결은 받지 않는다.
const { execFileSync } = require('node:child_process');
const { mkdtempSync, readFileSync, unlinkSync, rmdirSync, existsSync } = require('node:fs');
const { tmpdir } = require('node:os');
const { join } = require('node:path');
const { randomUUID } = require('node:crypto');
const assert = require('node:assert/strict');
const { createArchive, checkCoverage, digest } = require('./recovery_archive.cjs');

const db = 'supabase_db_gyman-webcheck';
const store = 'supabase_storage_gyman-webcheck';
const copy = 'gyman-recover-' + randomUUID();
const inventory = readFileSync(join(__dirname, 'recovery_inventory.sql'));
const check = readFileSync(join(__dirname, '../../src/supabase/operations/center_recovery_check.sql'));
const access = readFileSync(join(__dirname, '../../src/supabase/operations/center_access_check.sql'));
const security = readFileSync(join(__dirname, '../../src/supabase/operations/security_activity_check.sql'));
const dbPath = '/var/lib/postgresql/data';
const isolated = ['run', '--network', 'none', '--read-only', '--rm'];
const files = ['access', 'deletions', 'database', 'objects'];

function docker(args, input) {
  try {
    return execFileSync('docker', args, {
      input,
      stdio: 'pipe',
      timeout: 120000,
      maxBuffer: 256 * 1024 * 1024,
    });
  } catch (e) {
    // SQL 오류에 행 값이 포함될 수 있어 알려진 오류 유형만 출력한다.
    const reason = String(e.stderr).match(
      /permission denied|not found|not running|not exist|incompatible|not permitted|could not start|No space left|connection refused|unrecognized|invalid option/i
    );
    throw new Error('복원 검사 실패 · ' + args[0] + ' · ' + (reason?.[0] || e.status));
  }
}
function inspect(service, format) {
  return docker(['inspect', '--format', format, service]).toString().trim();
}
function owned(name, path, expected) {
  const id = inspect(name, '{{.Id}}');
  const label = inspect(name, '{{index .Config.Labels "com.supabase.cli.project"}}');
  const mounts = JSON.parse(inspect(name, '{{json .Mounts}}'));
  if (
    !/^[a-f0-9]{64}$/.test(expected) ||
    expected !== id ||
    label !== 'gyman-webcheck' ||
    inspect(id, '{{.State.Running}}') !== 'true' ||
    !mounts.some((m) => m.Type === 'volume' && m.Name === name && m.Destination === path)
  ) {
    throw new Error('격리 서버 식별자 또는 시험 볼륨 확인 필요');
  }
  return id;
}
function sql(service, statement) {
  const host = service === copy ? ['-h', '/tmp'] : [];
  return docker(
    [
      'exec',
      '-i',
      service,
      'psql',
      ...host,
      '-XqtA',
      '-U',
      'postgres',
      '-d',
      'postgres',
      '-v',
      'ON_ERROR_STOP=1',
    ],
    statement
  )
    .toString()
    .trim();
}

function readEvents(id) {
  // 트랜잭션 취소로 발생할 수 있는 번호 공백 대신 보관한 행의 전체 내용과 대조한다.
  const rows = sql(id, 'SELECT to_jsonb(a)::text FROM center_ops.staff_access a ORDER BY event_id;');
  if (!rows) throw new Error('업무 이력이 비어 있습니다.');
  return rows.split('\n').map((row) => JSON.parse(row));
}
function readDeletions(id) {
  return sql(id, 'SELECT deleted_user_id FROM public.account_deletion_logs ORDER BY deleted_user_id;');
}
function guardDeletions(required, recovered) {
  const present = new Set(recovered.split('\n'));
  if (!required || required.split('\n').some((actor) => !present.has(actor))) {
    throw new Error('복원본에 처리되지 않은 탈퇴가 있습니다.');
  }
}

function boot(archive, image) {
  docker([
    ...isolated,
    '-d',
    '--name',
    copy,
    '--tmpfs',
    '/tmp:rw,mode=1777',
    '--tmpfs',
    '/recovery:rw,size=512m,mode=0700,uid=100,gid=101',
    '--user',
    'postgres',
    '--entrypoint',
    '/bin/sh',
    image,
    '-c',
    'sleep 600',
  ]);
  for (const type of ['database', 'objects']) {
    const folder = '/recovery/' + type;
    docker(['exec', copy, 'mkdir', '-m', '700', folder]);
    docker(['exec', '-i', copy, 'tar', '-xzf', '-', '-C', folder], archive.restore(type));
  }
  const state = docker([
    'exec',
    '-e',
    'LC_ALL=C',
    copy,
    'pg_controldata',
    '/recovery/database',
  ]).toString();
  if (!/Database cluster state:\s+shut down\s*$/m.test(state))
    throw new Error('정상 종료된 DB만 복원할 수 있습니다.');
  // 네트워크, 외부 인증과 예약 작업을 차단한다. 원본의 DB 내부 계정과 정책은 그대로 대조한다.
  docker([
    'exec',
    copy,
    'sh',
    '-ec',
    [
      'printf "local all postgres trust\\n" > /tmp/local.conf',
      'pg_ctl -D /recovery/database -l /tmp/log -w -t 35 -o "-c listen_addresses= -c ssl=off -k /tmp -c hba_file=/tmp/local.conf -c wal_level=logical -c shared_preload_libraries=" start',
    ].join('\n'),
  ]);
}
function verify() {
  const from = owned(db, dbPath, process.argv[2]);
  const storage = owned(store, '/mnt', process.argv[3]);
  const image = inspect(from, '{{.Image}}');
  const stopped = [];
  const restartPolicy = inspect(from, '{{.HostConfig.RestartPolicy.Name}}');
  if (!['unless-stopped', 'no', 'always'].includes(restartPolicy))
    throw new Error('알 수 없는 격리 DB 재시작 설정');
  const dir = mkdtempSync(join(tmpdir(), 'gyman-backup-'));
  const archive = createArchive(dir);
  let paused = false;
  let phase = '사전 점검';
  try {
    sql(from, check);
    const manifest = sql(from, inventory);
    const events = readEvents(from);
    for (const kind of ['목록', '상세', '내보내기 요청', '파일 링크', 'INSERT']) {
      if (!events.some((e) => e.action === kind)) throw new Error('이력 누락 ' + kind);
    }
    for (const resource of ['messages', 'chat-images', 'class-videos', 'session_records']) {
      if (!events.some((e) => e.resource === resource)) throw new Error('검증 표본 누락 ' + resource);
    }
    if (
      events.some((e) => !e.actor_id || !e.source_ip || (e.action !== '내보내기 요청' && !e.member_id))
    ) {
      throw new Error('업무 담당자, 접속 주소 또는 대상 식별자 누락');
    }
    const deleted = readDeletions(from);
    guardDeletions(deleted, deleted);
    archive.save('deletions', Buffer.from(deleted));
    archive.save('access', Buffer.from(JSON.stringify(events)));
    assert.throws(() => archive.save('access', Buffer.from('')), /EEXIST/);
    const altered = readFileSync(join(dir, 'access'));
    altered[altered.length - 1] ^= 1;
    assert.throws(() => archive.read('access', altered));
    assert.throws(() => checkCoverage(events, events.slice(1)));
    assert.throws(() => guardDeletions(deleted, ''));
    console.log(
      '접근 이력 사본 ' + events.length + '건 · 중복 저장, 누락, 변경과 탈퇴 미반영 차단 통과'
    );

    phase = '격리 볼륨 정지 및 백업';
    // 시험 중 쓰기를 중지해 파일 본문과 메타데이터의 시점이 어긋나지 않게 한다.
    docker(['stop', '--time', '20', storage]);
    stopped.unshift(storage);
    // 일부 CLI는 셸을 PID 1로 사용해 컨테이너 신호만으로 DB가 정상 종료되지 않는다.
    docker(['update', '--restart=no', from]);
    paused = true;
    stopped.unshift(from);
    try {
      docker([
        'exec',
        '-u',
        'postgres',
        from,
        'pg_ctl',
        '-D',
        dbPath,
        '-m',
        'fast',
        '-w',
        '-t',
        '30',
        'stop',
      ]);
    } catch (error) {
      if (inspect(from, '{{.State.Running}}') === 'true') throw error;
    }
    docker(['stop', '--time', '5', from]);
    const volume = (id, cmd) =>
      docker([...isolated, '--volumes-from', id + ':ro', '--entrypoint', '/bin/sh', image, '-ec', cmd]);
    const hashes = 'find . -type f -exec sha256sum {} \\; | sort';
    const list = volume(storage, 'cd /mnt; ' + hashes);
    if (!list.length) throw new Error('복구할 가상 파일이 없습니다.');
    archive.save('database', volume(from, 'cd ' + dbPath + '; tar -czf - .'));
    archive.save('objects', volume(storage, 'cd /mnt; tar -czf - .'));
    phase = '독립 DB 기동';
    const start = Date.now();
    boot(archive, image);
    phase = '복원 대조';
    const restored = sql(copy, inventory);
    if (digest(restored) !== digest(manifest)) {
      const expected = new Set(manifest.split('\n'));
      const diff = restored
        .split('\n')
        .filter((line) => !expected.has(line))
        .map((line) => line.split('|')[0]);
      throw new Error('복원 행 대조 불일치 ' + diff.join(','));
    }
    const filesAfter = docker(['exec', copy, 'sh', '-ec', 'cd /recovery/objects; ' + hashes]);
    if (!list.equals(filesAfter)) throw new Error('파일 경로 또는 내용 불일치');
    guardDeletions(archive.restore('deletions').toString(), readDeletions(copy));
    checkCoverage(JSON.parse(archive.restore('access')), readEvents(copy));
    sql(copy, check);
    sql(copy, access);
    // 표와 권한의 일치 외에도 복원된 로그인·업무 경보가 실제로 발생하는지 확인한다.
    sql(copy, security);
    const counts = restored.split('\n');
    console.log(
      '독립 DB 복원 및 대조 ' +
        ((Date.now() - start) / 1000).toFixed(1) +
        '초 · 표 ' +
        (counts.length - 1) +
        '개, 정책 ' +
        counts.at(-1).split('|')[1] +
        '개, 파일 ' +
        list.toString().trim().split('\n').length +
        '개 일치'
    );
  } catch (error) {
    throw new Error(phase + ' · ' + error.message);
  } finally {
    archive.clear();
    const errors = [];
    function cleanup(action) {
      try {
        action();
      } catch {
        errors.push('정리 실패');
      }
    }
    if (docker(['ps', '-q', '--filter', 'name=^/' + copy + '$']).length)
      cleanup(() => docker(['stop', '-t', '1', copy]));
    if (paused) cleanup(() => docker(['update', '--restart=' + restartPolicy, from]));
    for (const id of stopped) cleanup(() => docker(['start', id]));
    for (const name of files) {
      const file = join(dir, name);
      if (existsSync(file)) cleanup(() => unlinkSync(file));
    }
    cleanup(() => rmdirSync(dir));
    if (errors.length) throw new Error('격리 서비스 또는 임시 파일 정리 확인 필요');
  }
}
try {
  verify();
} catch (error) {
  console.error(error.message.slice(0, 185));
  process.exitCode = 1;
}
