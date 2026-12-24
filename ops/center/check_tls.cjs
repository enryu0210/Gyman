const assert = require('node:assert/strict');
const https = require('node:https');
const { readFileSync } = require('node:fs');
const { X509Certificate, createHash } = require('node:crypto');
const { chromium } = require('playwright-core');

const base = 'https://127.0.0.1:58443/';
const ca = readFileSync(process.env.GYMAN_TLS_DIR + '/cert.pem');
const publicKey = new X509Certificate(ca).publicKey.export({ format: 'der', type: 'spki' });

function request(file) {
  return new Promise((resolve, reject) => {
    const req = https.get(base + file, { ca, timeout: 5000 }, (res) => {
      res.resume();
      res.on('end', () => resolve(res));
    });
    req.on('timeout', () => req.destroy(new Error('시간 초과')));
    req.on('error', reject);
  });
}

async function verify() {
  for (let trial = 0; trial < 15; trial++) {
    try {
      await request('support.html');
      break;
    } catch (error) {
      if (trial === 14) throw error;
      await new Promise((resolve) => setTimeout(resolve, 500));
    }
  }
  for (const path of ['', 'privacy.html', 'terms.html', 'support.html', 'pilot/', 'pilot/field.html']) {
    const page = await request(path);
    assert.equal(page.statusCode, 200);
    assert.equal(page.headers['cache-control'], 'no-store');
    assert.equal(page.headers['referrer-policy'], 'no-referrer');
    assert.equal(page.headers['x-frame-options'], 'DENY');
    assert.equal(page.headers['cross-origin-resource-policy'], 'same-origin');
    assert.equal(page.headers['x-content-type-options'], 'nosniff');
    const policy = page.headers['content-security-policy'];
    assert.ok(policy.includes("script-src 'self' 'wasm-unsafe-eval'"));
    assert.ok(policy.includes("frame-ancestors 'none'") && policy.includes("form-action 'none'"));
  }
  for (const path of ['.hidden', 'setup.sql', 'test.key', 'main.dart.js.map']) {
    assert.equal((await request(path)).statusCode, 404);
  }
  // 임시 인증서 하나만 허용하며 위에서 별도로 이름과 신뢰 사슬을 확인한다.
  const pin = createHash('sha256').update(publicKey).digest('base64');
  const browser = await chromium.launch({
    channel: 'chrome',
    args: ['--ignore-certificate-errors-spki-list=' + pin],
  });
  try {
    const page = await browser.newPage({ viewport: { width: 390, height: 844 } });
    await page.route('**/*', (r) => (r.request().url().startsWith(base) ? r.continue() : r.abort()));
    await page.goto(base + 'support.html');
    await page.locator('a[href="privacy.html"]').click();
    const text = await page.locator('main').innerText();
    for (const term of [
      '2026-12-24.center.2',
      '가상 자료',
      '7일 측정표',
      '회원 초대',
      '72시간',
      '접근 이력',
      '복구용 자료',
      '장일호',
    ]) {
      assert.ok(text.includes(term), term);
    }
    assert.ok(!text.includes('GitHub Pages') && !text.includes('{{'));
    assert.ok(
      await page.evaluate(() => isSecureContext && document.documentElement.scrollWidth <= innerWidth)
    );
    await page.locator('a[href="terms.html"]').click();
    assert.match(await page.locator('main').innerText(), /2026-12-17/);
    console.log('로컬 HTTPS 6개 경로, 차단 4개, 모바일 문서 확인 통과');
  } finally {
    await browser.close();
  }
}

verify().catch((error) => {
  console.error(error.message.slice(0, 120));
  process.exitCode = 1;
});
