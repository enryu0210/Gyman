import { test } from 'node:test';
import assert from 'node:assert/strict';
import { mkdir, readFile } from 'node:fs/promises';
import { chromium, webkit } from 'playwright-core';
import { openStudio } from '../serve.mjs';
import { trace } from './trace.mjs';

const engine = process.env.STUDIO_WEBKIT === '1' ? webkit : chromium;
test(
  '휴대폰에서 두 표시를 눌러 각각의 최대 변화로 이동하고 파일 교체 시 표시를 비운다',
  { timeout: 60000 },
  async (t) => {
    const server = await openStudio();
    t.after(() => server.close());
    const browser = await engine.launch();
    t.after(() => browser.close());
    const page = await browser.newPage({
      viewport: { width: 390, height: 844 },
      deviceScaleFactor: 2,
      isMobile: true,
      hasTouch: true,
      locale: 'ko-KR',
    });
    const errors = [];
    page.on('pageerror', (e) => errors.push(e.message));
    const { samples, scenes } = trace({
      aspect: 9 / 16,
      move: (time, active) =>
        active
          ? {
              inward: time === 0.6 ? 0.04 : time <= 1 ? 0.03 : 0,
              tilt: time === 1 ? 0.024 : time >= 0.6 ? 0.015 : 0,
            }
          : {},
    });
    // 공개 영상 속 사람의 실제 결과와 섞이지 않도록 테스트에서만 분석 출력을 대체한다.
    // 시간 탐색, 구간 추출과 화면 갱신은 앱 코드를 그대로 사용한다.
    const source = await readFile(new URL('../analysis.js', import.meta.url), 'utf8');
    await page.route('**/analysis.js', (route) =>
      route.fulfill({
        contentType: 'text/javascript',
        body:
          source.replace('export async function analyze(', 'async function unused(') +
          '\nexport async function analyze(){return ' +
          JSON.stringify({ samples, scenes }) +
          ';}',
      }),
    );
    await page.goto('http://127.0.0.1:' + server.address().port);
    const rows = page.locator('#flagList button');
    await rows.first().waitFor({ state: 'visible' });
    assert.equal(await rows.count(), 2);
    assert.equal(await page.locator('#bands i').count(), 2);
    assert.match(await rows.first().textContent(), /무릎 모임 의심.*00:00.40.*00:01.00.*40%/);
    assert.match(await rows.last().textContent(), /좌우 불균형 의심.*00:00.60.*00:01.20.*17°/);
    assert.equal(await page.locator('#flagList [aria-current=true]').count(), 2);
    await mkdir('results/studio', { recursive: true });
    for (const [width, height] of [
      [320, 640],
      [390, 844],
      [844, 390],
    ]) {
      await page.setViewportSize({ width, height });
      await page.locator('#flags').evaluate((n) => n.scrollIntoView({ block: 'center' }));
      assert.ok(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth));
      assert.ok(
        await rows.evaluateAll((buttons) =>
          buttons.every((b) => b.clientHeight >= 44 && b.scrollWidth <= b.clientWidth),
        ),
      );
      if (width !== 844)
        await page.screenshot({
          path: 'results/studio/' + engine.name() + '-flags-' + width + '.png',
        });
      if (width === 320)
        await page
          .locator('#inspector')
          .screenshot({ path: 'results/studio/' + engine.name() + '-flag-card.png' });
      for (const [i, mode, peak] of [
        [0, 'knees', 0.6],
        [1, 'balance', 1],
      ]) {
        await rows.nth(i).tap();
        await page.waitForFunction((time) => {
          const v = document.querySelector('#video');
          return v.paused && !v.seeking && Math.abs(v.currentTime - time) < 0.05;
        }, peak);
        assert.equal(
          await page.locator('[data-mode="' + mode + '"]').getAttribute('aria-pressed'),
          'true',
        );
        assert.equal(await page.locator('#activeFlag').isVisible(), true);
        assert.ok(
          await page
            .locator('#stage')
            .evaluate((e) => e.getBoundingClientRect().bottom <= innerHeight + 1),
        );
      }
    }
    await page.locator('#standing').tap();
    await page.locator('#activeFlag').waitFor({ state: 'hidden' });
    assert.equal(await page.locator('#flagList [aria-current=true]').count(), 0);
    await page
      .locator('#file')
      .setInputFiles({ name: 'broken.mp4', mimeType: 'video/mp4', buffer: Buffer.from('x') });
    await page.locator('#problem').waitFor({ state: 'visible' });
    assert.equal(await rows.count(), 0);
    assert.equal(await page.locator('#bands i').count(), 0);
    assert.equal(await page.locator('#flags').isVisible(), false);
    assert.deepEqual(errors, []);
  },
);
