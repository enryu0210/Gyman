// 격리 프록시의 요약 로그만 검사한다. 잘못된 형식도 원문을 콘솔로 내보내지 않는다.
const { execFileSync } = require('node:child_process');
const assert = require('node:assert/strict');

async function verify(proxy) {
  assert.match(proxy, /^[a-f0-9]{64}$/);
  const docker = (...args) => execFileSync('docker', args, {
    stdio: 'pipe', encoding: 'utf8', timeout: 10000,
  }).trim();
  assert.equal(docker('port', proxy, '58321'), '127.0.0.1:58321');
  const marker = 'gyman-private-probe';
  const root = 'http://127.0.0.1:58321/storage/v1/object/';
  // 앱 호출 없이 저장소로 보낸 요청도 기록되는지 가짜 토큰으로 확인한다.
  const before = docker('logs', proxy).split('\n').filter(Boolean).length;
  for (const route of ['sign/', 'authenticated/']) {
    const result = await fetch(root + route + marker + '/photo?token=' + marker, {
      redirect: 'error', signal: AbortSignal.timeout(10000),
    });
    await result.arrayBuffer();
    assert.ok(result.status >= 400 && result.status < 500);
  }
  const raw = docker('logs', proxy);
  assert.ok(!raw.includes(marker));
  const rows = raw.split('\n').filter(Boolean).map((line) => JSON.parse(line));
  for (const row of rows) {
    assert.deepEqual(Object.keys(row).sort(), ['method', 'operation', 'request', 'status', 'time']);
    assert.match(row.request, /^[a-f0-9]{32}$/);
    assert.match(row.method, /^(GET|HEAD|POST|DELETE|PUT|PATCH|OTHER)$/);
    assert.match(row.operation, /^(storage|signed|app)$/);
    assert.ok(Number.isFinite(Date.parse(row.time)) && Number.isInteger(row.status));
  }
  for (const type of ['storage', 'signed']) {
    assert.ok(rows.slice(before).some((r) => r.operation === type && r.status >= 400));
  }
  if (process.argv.includes('--full')) {
    // 브라우저의 사전 요청 성공만으로 실제 파일 처리까지 통과하지 않도록 한다.
    for (const [type, method] of [['storage', 'GET'], ['signed', 'POST'], ['signed', 'GET'], ['app', 'POST']]) {
      assert.ok(rows.some((r) => r.operation === type && r.method === method && r.status >= 200 && r.status < 300));
    }
  }
  console.log('저장소 직접 요청과 서명 경로 구분, 원문 제외 확인', rows.length, '건');
}
verify(process.argv[2]).catch(() => {
  console.error('격리 저장소 접근 기록 검증 실패');
  process.exitCode = 1;
});
