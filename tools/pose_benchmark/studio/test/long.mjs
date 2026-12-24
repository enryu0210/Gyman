import { chromium } from 'playwright-core';
import assert from 'node:assert/strict';
import { openStudio } from '../serve.mjs';
import { execFile } from 'node:child_process';
import { promisify } from 'node:util';
import { once } from 'node:events';

// 워커 및 디코딩 메모리는 페이지의 자바스크립트 힙만으로 볼 수 없다.
// 별도로 띄운 시험 브라우저의 프로세스만 골라 전용 메모리 합계를 표본으로 남긴다.
async function privateMiB(session) {
  if (process.platform !== 'win32') return null;
  const { processInfo } = await session.send('SystemInfo.getProcessInfo');
  const ids = processInfo.map((p) => p.id).filter((id) => Number.isSafeInteger(id) && id > 0);
  assert.ok(ids.length);
  const command =
    '(Get-Process -Id ' +
    ids.join(',') +
    ' -ErrorAction SilentlyContinue | Measure-Object -Property PrivateMemorySize64 -Sum).Sum';
  const { stdout } = await promisify(execFile)(
    'powershell.exe',
    ['-NoProfile', '-NonInteractive', '-Command', command],
    { windowsHide: true },
  );
  assert.ok(Number(stdout) > 0);
  return Math.round(Number(stdout) / 1048576);
}

// 데이터 준비 시간을 빼고 브라우저의 파일 선택, 디코딩, 추론, 결과 표시를 모두 잰다.
const server = await openStudio();
const browser = await chromium.launch();
try {
  const page = await browser.newPage({
    viewport: { width: 390, height: 844 },
    deviceScaleFactor: 2,
    hasTouch: true,
    isMobile: true,
    locale: 'ko-KR',
  });
  const url = 'http://127.0.0.1:' + server.address().port;
  const errors = [];
  page.on('pageerror', (e) => errors.push(e.message));
  await page.route('**/example.mp4', (r) => r.abort());
  await page.goto(url);
  await page.locator('#problem').waitFor({ state: 'visible' });
  const session = await browser.newBrowserCDPSession();
  const memory = { before: await privateMiB(session) };
  const choose = () => page.locator('#file').setInputFiles('results/validation/long.mp4');
  // Chromium은 계산 워커가 끝난 뒤에도 하위 스레드의 종료를 비동기로 알릴 수 있다.
  const waitUntilReleased = async () => {
    const signal = AbortSignal.timeout(12000);
    await Promise.all(page.workers().map((worker) => once(worker, 'close', { signal })));
    assert.equal(page.workers().length, 0);
  };
  const progress = async (minimum) => {
    await page.waitForFunction(
      (value) =>
        document.querySelector('progress').value >= value ||
        !document.querySelector('.notice').hidden,
      minimum,
      {
        timeout: 180000,
      },
    );
    assert.equal(
      await page.locator('#problem').isVisible(),
      false,
      await page.locator('#problem').textContent(),
    );
  };
  const fits = async () =>
    assert.ok(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth));
  const start = performance.now();
  await choose();
  await progress(10);
  await page.setViewportSize({ width: 844, height: 390 });
  await fits();
  memory.early = await privateMiB(session);
  await page.setViewportSize({ width: 390, height: 844 });
  await progress(50);
  memory.middle = await privateMiB(session);
  await progress(86);
  memory.late = await privateMiB(session);
  await page.waitForFunction(
    () =>
      !document.querySelector('.controls').disabled || !document.querySelector('.notice').hidden,
    null,
    { timeout: 240000 },
  );
  const seconds = Number(((performance.now() - start) / 1000).toFixed(2));
  assert.equal(
    await page.locator('#problem').isVisible(),
    false,
    await page.locator('#problem').textContent(),
  );
  const duration = await page.locator('video').evaluate((v) => v.duration);
  assert.ok(Math.abs(duration - 120) < 0.1);
  const labels = await page.locator('.timestamp').allTextContents();
  assert.ok(labels.length > 0);
  console.log(JSON.stringify({ duration, seconds, scenes: labels.length }));
  await fits();
  await waitUntilReleased();
  memory.shown = await privateMiB(session);
  // 같은 파일도 연달아 고를 수 있어야 하며 취소된 작업은 다음 작업의 결과를 덮어쓰면 안 된다.
  await choose();
  await progress(2);
  await page.locator('#stop').tap();
  await page.locator('#problem').waitFor({ state: 'visible' });
  assert.equal(await page.locator('.timestamp').count(), 0);
  await waitUntilReleased();
  await choose();
  await progress(2);
  assert.ok(page.workers().length);
  await page.locator('#coachMode').tap();
  await waitUntilReleased();
  // Chromium은 해제한 주소를 currentSrc에 남기므로 실제 재생 데이터와 로드 상태를 확인한다.
  await page.waitForFunction(() => {
    const video = document.getElementById('video');
    return (
      !video.hasAttribute('src') &&
      video.networkState === video.NETWORK_EMPTY &&
      video.readyState === video.HAVE_NOTHING
    );
  });
  assert.equal(page.workers().length, 0);
  assert.equal(await page.locator('#coachIntro').isVisible(), true);
  memory.cleared = await privateMiB(session);
  assert.deepEqual(errors, []);
  console.log(
    JSON.stringify({
      duration,
      seconds,
      scenes: labels.length,
      goal: seconds <= 60,
      privateMiB: memory,
    }),
  );
} finally {
  await browser.close();
  server.close();
}
