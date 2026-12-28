const { test } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const http = require('node:http');
const os = require('node:os');
const path = require('node:path');
const { once } = require('node:events');
const { publish } = require('./archive_health.cjs');
const { notify } = require('./archive_notify.cjs');

test('격리 수신처에서 전송 실패 재시도, 중복 방지, 복구와 중단 확인', async (t) => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'gyman-notify-'));
  const file = path.join(dir, 'status');
  const requests = [];
  const server = http.createServer(async (req, res) => {
    let body = '';
    for await (const chunk of req) body += chunk;
    requests.push(JSON.parse(body));
    res.writeHead(requests.length === 1 ? 503 : 204).end();
  });
  t.after(() => {
    server.close();
    fs.rmSync(dir, { recursive: true });
  });
  server.listen(0, '127.0.0.1');
  await once(server, 'listening');
  const send = () => notify(file, 'http://127.0.0.1:' + server.address().port);
  await assert.rejects(notify(file, 'http://example.com'), /주소/);
  publish(file, true);
  await send();
  assert.equal(requests.length, 0);
  publish(file, false);
  await assert.rejects(send(), /수신 실패/);
  await send();
  await send();
  publish(file, true);
  await send();
  await send();
  publish(file, true, Date.now() - 301000);
  await send();
  assert.equal(requests.length, 4);
  assert.deepEqual(requests[0], requests[1]);
  assert.match(requests[1].text, /경보/);
  assert.match(requests[2].text, /복구/);
  assert.match(requests[3].text, /중단/);
  assert.ok(requests.every((r) => Object.keys(r).length === 1 && !r.text.includes(dir)));
});
