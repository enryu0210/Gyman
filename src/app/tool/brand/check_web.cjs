// 격리 빌드만 검사한다. 로그인 창을 열 때도 기기나 실제 회원 계정에 연결하지 않는다.
const assert = require('node:assert/strict');
const fs = require('node:fs/promises');
const path = require('node:path');
const { chromium } = require('playwright-core');
const { pathToFileURL } = require('node:url');

const root = path.resolve(process.argv[2] || '.');
const preview = process.argv[3]?.startsWith('--') ? null : process.argv[3];
const host = 'http://127.0.0.1:58300';
const source = path.resolve(__dirname, '../../../../assets/brand/Gyman');

async function capture(page, name) {
  if (preview) await page.screenshot({ path: path.join(preview, name + '.png') });
}

async function verifyIcons() {
  const manifest = JSON.parse(await fs.readFile(path.join(root, 'manifest.json')));
  assert.equal(manifest.icons.length, 5);
  for (const {src, sizes} of manifest.icons) {
    const file = path.join(root, new URL(src, host).pathname);
    const size = Number(sizes.split('x')[0]);
    const original = size === 1024 ? 'Gyman-AppStore-1024.png' : 'web/gyman-' + size + '.png';
    assert.ok((await fs.readFile(file)).equals(await fs.readFile(path.join(source, original))), src);
  }
  for (const [file, original] of [
    ['favicon.png', 'favicon-32.png'], ['favicon.ico', 'favicon.ico'],
    ['apple-touch-icon.png', 'apple-touch-icon.png'],
    ['assets/assets/brand/icon_mark.png', 'gyman-192.png'],
  ]) {
    assert.ok((await fs.readFile(path.join(root, file))).equals(
      await fs.readFile(path.join(source, 'web', original))), file);
  }
}

async function checkLaunch(browser, width, height, dark) {
  const page = await browser.newPage({
    viewport: {width, height}, locale: 'ko-KR', colorScheme: dark ? 'dark' : 'light',
    serviceWorkers: 'block',
  });
  const errors = [];
  page.on('pageerror', e => errors.push(e.name));
  let proceed;
  const gate = new Promise(resolve => { proceed = resolve; });
  let failOnce = dark;
  // 화면을 촬영할 때만 엔진 시작을 잠시 보류한다. 실제 앱에는 대기 시간을 두지 않는다.
  await page.route('**/*', async route => {
    const url = new URL(route.request().url());
    if (url.origin !== host) return route.abort();
    if (url.pathname === '/flutter_bootstrap.js') {
      if (failOnce) {
        failOnce = false;
        return route.abort();
      }
      await gate;
    }
    const file = url.pathname.endsWith('/') ? url.pathname + 'index.html' : url.pathname;
    if (!/^\/[\w./-]+$/.test(file) || file.split('/').some(part => part.startsWith('.'))) {
      return route.abort();
    }
    return route.fulfill({ path: path.join(root, file) });
  });
  try {
    await page.goto(host, {waitUntil: 'domcontentloaded'});
    if (dark) {
      const retry = page.getByRole('button', {name: '다시 시도'});
      await retry.waitFor({timeout: 5000});
      await Promise.all([
        page.waitForEvent('domcontentloaded'),
        retry.click({noWaitAfter: true}),
      ]);
    }
    const image = page.locator('#launch img');
    await image.waitFor();
    assert.equal(await image.evaluate(async el => { await el.decode(); return el.naturalWidth; }), 960);
    assert.ok(await page.locator('#launch-help').isHidden());
    await capture(page, 'launch-' + width);
    proceed();
    await page.locator('#launch').waitFor({state:'detached', timeout: 45000});
    const toggle = page.locator('flt-semantics-placeholder');
    await toggle.waitFor({state:'attached'});
    await toggle.evaluate(el => el.click());
    await page.getByRole('textbox', { name: '이메일', exact: true }).waitFor();
    await page.getByRole('button', { name: '로그인', exact: true }).waitFor();
    await page.waitForFunction(() => performance.getEntriesByType('resource')
      .some(item => item.name.endsWith('assets/brand/icon_mark.png')));
    await page.evaluate(() => document.fonts.ready);
    await page.waitForTimeout(450);
    await capture(page, 'login-' + width);
    for (const section of ['/terms.html','/privacy.html','/support.html','/pilot/','/pilot/field.html']) {
      await page.goto(host + section);
      assert.equal(await page.locator('.logo img').evaluate(el => el.naturalWidth), 192);
      assert.ok(await page.locator('link[rel="icon"]').count());
      assert.ok(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth));
    }
    assert.deepEqual(errors, []);
    console.log(width + 'px · 스플래시와 로그인, 문서·체험 5면 통과' + (dark ? ' · 시작 실패와 재시도 통과' : ''));
  } finally {
    proceed();
    await page.close();
  }
}

async function checkStudio(browser) {
  const studio = path.resolve(__dirname, '../../../../tools/pose_benchmark/studio/serve.mjs');
  const { openStudio } = await import(pathToFileURL(studio).href);
  const server = await openStudio();
  const page = await browser.newPage({ viewport: {width: 390, height: 844} });
  try {
    await page.goto('http://127.0.0.1:' + server.address().port);
    assert.equal(await page.locator('.brand img').evaluate(el => el.naturalWidth), 192);
    assert.equal(await page.locator('link[rel="icon"]').getAttribute('href'), '/favicon.png');
    console.log('자세 분석 웹의 상단 로고와 탭 아이콘 통과');
  } finally {
    await page.close();
    server.close();
  }
}

async function run() {
  const index = await fs.readFile(path.join(root, 'index.html'), 'utf8');
  assert.ok(index.includes('http://127.0.0.1:58321'), '격리 웹 빌드가 필요합니다.');
  await verifyIcons();
  const browser = await chromium.launch({channel:'chrome', headless:true});
  try {
    await checkLaunch(browser, 390, 844, false);
    await checkLaunch(browser, 1280, 800, true);
    if (process.argv.includes('--studio')) await checkStudio(browser);
  } finally {
    await browser.close();
  }
}

run().catch(error => { console.error(error); process.exitCode = 1; });
