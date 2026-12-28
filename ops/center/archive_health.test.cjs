const { test } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { spawnSync } = require('node:child_process');
const { publish, check } = require('./archive_health.cjs');

test('보관 상태 누락, 정상, 지연, 실패, 복구 및 손상 구분', (t) => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'gyman-health-'));
  t.after(() => fs.rmSync(dir, { recursive: true }));
  const file = path.join(dir, 'status.json');
  assert.ok(check(file));
  publish(file, true, 1000);
  assert.equal(check(file, 300999), null);
  assert.match(check(file, 301000), /중단/);
  assert.ok(check(file, 999));
  // 실제 DB 연결 정보를 넘기지 않고 설정 누락으로 실패를 유도한다.
  const result = spawnSync(process.execPath, [path.join(__dirname, 'access_archive.cjs')], {
    env: { GYMAN_AUDIT_STATUS_FILE: file },
  });
  assert.equal(result.status, 1);
  assert.match(check(file), /실패/);
  publish(file, true);
  assert.equal(check(file), null);
  fs.writeFileSync(file, '{');
  assert.ok(check(file));
  assert.ok(check(undefined));
});
