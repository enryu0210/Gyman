import { chromium } from 'playwright-core';
import { createHash } from 'node:crypto';
import { readFile, writeFile, mkdir } from 'node:fs/promises';
import assert from 'node:assert/strict';
import { openStudio } from '../serve.mjs';

const cases = JSON.parse(await readFile(new URL('./squats.json', import.meta.url), 'utf8'));
const directory = 'results/validation';
const nameOf = (name) => (name === 'pose_squats' ? 'data' : directory) + '/' + name + '.mp4';

// 기준점 간격은 0.8초보다 길다. 하나의 장면을 중복 득점하지 않는다.
function match(times, observed) {
  const errors = [];
  const remaining = new Set(observed.keys());
  for (const target of times) {
    const near = [...remaining].sort(
      (a, b) => Math.abs(observed[a] - target) - Math.abs(observed[b] - target),
    )[0];
    if (near === undefined || Math.abs(observed[near] - target) > 0.40001) continue;
    errors.push(Math.abs(observed[near] - target));
    remaining.delete(near);
  }
  return {
    matches: errors.length,
    missed: times.length - errors.length,
    extra: remaining.size,
    meanError: errors.length
      ? Number((errors.reduce((a, b) => a + b, 0) / errors.length).toFixed(4))
      : null,
  };
}

await mkdir(directory, { recursive: true });
for (const { name, sha256 } of cases) {
  const bytes = await readFile(nameOf(name)).catch(() => {
    throw Error(name + ' 시험 영상이 필요합니다. docs/squat_validation.md를 확인하세요.');
  });
  assert.equal(
    createHash('sha256').update(bytes).digest('hex'),
    sha256,
    name + ' 파일이 기준과 다릅니다.',
  );
}

// 측면 첫 최저점의 화면상 세 점에서 코사인 법칙으로 비교값을 얻는다.
// 앱의 각도 함수와 독립적으로 계산해 같은 구현을 정답으로 쓰지 않는다.
async function compareAngle(page, time, [hx, hy, kx, ky, ax, ay]) {
  const thigh = Math.hypot(hx - kx, hy - ky);
  const shin = Math.hypot(kx - ax, ky - ay);
  const diagonal = Math.hypot(ax - hx, ay - hy);
  const reference = Math.round(
    (Math.acos((thigh ** 2 + shin ** 2 - diagonal ** 2) / (2 * thigh * shin)) * 180) / Math.PI,
  );
  await page.locator('#scrub').evaluate((slider, t) => {
    slider.value = t;
    slider.dispatchEvent(new Event('input'));
  }, time);
  await page.waitForFunction(() => !document.querySelector('#video').seeking);
  const measured = parseInt(await page.locator('#valueA').textContent(), 10);
  return { reference, measured: Number.isFinite(measured) ? measured : null };
}

const browser = await chromium.launch();
const server = await openStudio();
try {
  const url = 'http://127.0.0.1:' + server.address().port;
  const errors = [];
  const page = await browser.newPage({
    viewport: { width: 390, height: 844 },
    deviceScaleFactor: 2,
    hasTouch: true,
    isMobile: true,
    locale: 'ko-KR',
  });
  page.on('pageerror', (error) => errors.push(error.message));
  // 예시를 건너뛰고 실제 파일 선택 경로만 측정한다. 네트워크는 루프백으로 제한한다.
  await page.route('**/*', (route) => {
    const req = route.request();
    if (req.url().startsWith('blob:')) return route.continue();
    if (new URL(req.url()).origin !== url || !['GET', 'HEAD'].includes(req.method())) {
      errors.push('허용하지 않은 통신');
      return route.abort();
    }
    if (req.url() === url + '/example.mp4') return route.abort();
    return route.continue();
  });
  await page.goto(url);
  await page.locator('#problem').waitFor({ state: 'visible' });
  const results = [];
  for (const { name, times, knee } of cases) {
    const start = performance.now();
    await page.locator('#file').setInputFiles(nameOf(name));
    await page.waitForFunction(
      () =>
        !document.querySelector('.controls').disabled || !document.querySelector('.notice').hidden,
      null,
      { timeout: 120000 },
    );
    assert.equal(await page.locator('#problem').isVisible(), false, name + ' 파일 열기 실패');
    const seconds = Number(((performance.now() - start) / 1000).toFixed(2));
    const labels = await page.locator('#list .timestamp').allTextContents();
    const observed = labels.map((label) => {
      const [m, s] = label.split(':');
      return Number(m) * 60 + Number(s);
    });
    const flags = await page.locator('#flagList button').allTextContents();
    assert.equal(await page.locator('#bands i').count(), flags.length);
    const note = await page.locator('#flagNote').textContent();
    const reviewed = Number(note.match(/최저점 (\d+)개/)?.[1] ?? 0);
    assert.ok(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth));
    assert.deepEqual(errors, []);
    if (!name.startsWith('front')) assert.equal(reviewed, 0, name + ' 정면 구분 오류');
    const angle = knee ? await compareAngle(page, times[0], knee) : undefined;
    const withheld = await page
      .locator('#reasonList button')
      .evaluateAll((nodes) => nodes.map((node) => node.dataset.reason));
    assert.equal(reviewed + withheld.length, observed.length);
    const result = {
      name,
      angle,
      observed,
      ...match(times, observed),
      reviewed,
      withheld,
      flags,
      seconds,
    };
    results.push(result);
    console.log(JSON.stringify(result));
    await writeFile(directory + '/scores.json', JSON.stringify(results, null, 2) + '\n');
  }
} finally {
  await browser.close();
  server.close();
}
