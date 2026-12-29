import { chromium } from 'playwright-core';
import assert from 'node:assert/strict';
import { openStudio } from '../serve.mjs';
import { markAngle } from './mark-angle.mjs';

// 실제 모델이 돌 때에도 확정 전 추론을 막고 중단한 판정은 보존하는지 확인한다.
const server = await openStudio();
const browser = await chromium.launch();
try {
  const page = await browser.newPage({
    isMobile: true,
    hasTouch: true,
    viewport: { width: 390, height: 844 },
    deviceScaleFactor: 2,
    locale: 'ko-KR',
  });
  const url = 'http://127.0.0.1:' + server.address().port;
  const id = (key) => page.locator('#' + key);
  const tap = (key) => id(key).tap();
  const errors = [];
  let workers = 0;
  page.on('pageerror', (e) => errors.push(e.message));
  page.on('worker', () => workers++);
  page.context().on('request', (r) => {
    if (r.url().startsWith('blob:')) return;
    if (new URL(r.url()).origin !== url || !['GET', 'HEAD'].includes(r.method()))
      errors.push('외부 또는 쓰기 요청');
  });
  const open = async (name) => {
    await id('file').setInputFiles('results/validation/' + name + '.mp4');
    await id('beginMark').waitFor({ state: 'visible' });
    assert.equal(await id('inspector').isVisible(), false);
    assert.equal(await id('evaluate').isEnabled(), false);
  };
  await page.goto(url + '/#coach');
  await open('two');
  await tap('noMark');
  await page.locator('[data-label=balance]').tap();
  await tap('unknownMark');
  assert.equal(workers, 0);
  await tap('evaluate');
  await id('coach').waitFor({ state: 'visible', timeout: 45000 });
  assert.match(await id('markMessage').textContent(), /두 사람/);
  assert.equal(await id('saveLabels').isEnabled(), true);
  assert.equal(await id('comparison').isVisible(), false);
  console.log('복수 인물 재촬영 안내와 판정 보존 확인');
  // 검증 영상 양옆에 여백만 더해 두 전신이 화면 가운데에서 가까워진 구도를 재현한다.
  const pairChecks = await page.locator('#video').evaluate(async (source) => {
    const { createTracker } = await import('/tracking.js');
    const { waitFor } = await import('/analysis.js');
    const worker = new Worker('/inference.js', { type: 'module' });
    const signal = AbortSignal.timeout(30000);
    const video = document.createElement('video');
    const url = source.currentSrc;
    const canvas = document.createElement('canvas');
    const ctx = canvas.getContext('2d');
    const infer = (pixels) => waitFor(worker, 'message', signal, () =>
      worker.postMessage({ pixels }, [pixels.buffer]));
    try {
      await waitFor(video, 'loadeddata', signal, () => { video.src = url; });
      canvas.width = Math.round(video.videoWidth / 0.72);
      canvas.height = video.videoHeight;
      const tracker = createTracker(canvas, infer);
      const checks = [];
      for (const time of [0.8, 1]) {
        await waitFor(video, 'seeked', signal, () => { video.currentTime = time; });
        ctx.fillRect(0, 0, canvas.width, canvas.height);
        ctx.drawImage(video, (canvas.width - video.videoWidth) / 2, 0);
        checks.push(await tracker.hasPair(true));
      }
      return checks;
    } finally {
      worker.terminate();
      video.removeAttribute('src');
      video.load();
    }
  });
  assert.deepEqual(pairChecks, [true, true]);
  console.log('중앙에 모인 두 사람을 0.2초 간격으로 연속 확인');
  const runs = workers;
  await open('front7');
  // 화면과 집계의 연결만 시험하는 임의 구간이다. 사람의 판정이나 정확도 측정에는 쓰지 않는다.
  for (const [time, button] of [
    [2.8, 'beginMark'],
    [3.6, 'finishMark'],
  ]) {
    await id('scrub').evaluate((e, t) => {
      e.value = t;
      e.dispatchEvent(new Event('input'));
    }, time);
    await tap(button);
  }
  await page.locator('[data-label=balance]').tap();
  await tap('unknownMark');
  await markAngle(page);
  assert.equal(workers, runs);
  await tap('evaluate');
  await tap('stop');
  await page.locator('[data-label=knees]').tap();
  assert.equal(await page.locator('#markedRanges div').count(), 1);
  assert.equal(await id('evaluate').isEnabled(), true);
  await tap('evaluate');
  await id('comparison').waitFor({ state: 'visible', timeout: 90000 });
  assert.match(await id('coverage').textContent(), /비교 가능 5개/);
  assert.match(await id('scoreRows').textContent(), /놓침 1/);
  assert.match(await id('scoreRows').textContent(), /판단 불가/);
  assert.match(await id('angleResult').textContent(), /AI [0-9.]+°/);
  assert.ok(workers > runs);
  assert.deepEqual(errors, []);
  console.log('선표시, 중단, 재시도 및 실제 모델의 구간 대조 확인');
} finally {
  await browser.close();
  server.close();
}
