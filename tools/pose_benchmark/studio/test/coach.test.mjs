import { test } from 'node:test';
import assert from 'node:assert/strict';
import { chromium, webkit } from 'playwright-core';
import { readFile, mkdir } from 'node:fs/promises';
import { trace } from './trace.mjs';
import { openStudio } from '../serve.mjs';
import { markAngle } from './mark-angle.mjs';

const engine = process.env.STUDIO_WEBKIT === '1' ? webkit : chromium;
test(
  '트레이너가 먼저 표시하고 비교·저장할 때까지 파일과 좌표를 전송하지 않는다',
  { timeout: 75000 },
  async (t) => {
    const server = await openStudio();
    t.after(() => server.close());
    const b = await engine.launch();
    t.after(() => b.close());
    const p = await b.newPage({
      isMobile: true,
      hasTouch: true,
      viewport: { width: 390, height: 844 },
      locale: 'ko-KR',
      deviceScaleFactor: 2,
    });
    const errors = [];
    const url = 'http://127.0.0.1:' + server.address().port;
    let analyzed = 0;
    const id = (key) => p.locator('#' + key);
    const tap = (key) => id(key).tap();
    const scrub = async (time) => {
      await id('scrub').evaluate((e, t) => {
        e.value = t;
        e.dispatchEvent(new Event('input'));
      }, time);
      await p.waitForFunction(() => !document.querySelector('video').seeking);
    };
    const save = async () => {
      const done = p.waitForEvent('download');
      await tap('saveLabels');
      return JSON.parse(await readFile(await (await done).path(), 'utf8'));
    };
    p.on('pageerror', (err) => errors.push(err.message));
    p.context().on('request', (r) => {
      if (r.url().startsWith('blob:')) return;
      if (new URL(r.url()).origin !== url || r.method() !== 'GET')
        errors.push(r.method() + ' 외부 또는 쓰기 요청');
      if (r.url().endsWith('.onnx') || r.url().endsWith('inference.js')) analyzed++;
    });
    // 두 변화가 동시에 발생하는 정답이 있는 회귀 시험이다. 영상 속 인물의 결과와 무관하다.
    const { samples, scenes } = trace({
      aspect: 9 / 16,
      move: (_, active) => (active ? { inward: 0.04, tilt: 0.02 } : {}),
    });
    const source = await readFile(new URL('../analysis.js', import.meta.url), 'utf8');
    await p.route('**/analysis.js', (r) =>
      r.fulfill({
        contentType: 'text/javascript',
        body:
          source.replace('export async function analyze(', 'async function unused(') +
          '\nexport async function analyze(){window.runs=(window.runs??0)+1;return ' +
          JSON.stringify({ samples, scenes }) +
          ';}',
      }),
    );
    await p.goto(url + '/#coach');
    await tap('practice');
    await id('beginMark').waitFor({ state: 'visible' });
    assert.equal(await id('inspector').isVisible(), false);
    assert.equal(await id('overlay').isVisible(), false);
    assert.equal(await id('evaluate').isEnabled(), false);
    for (const [width, height] of [
      [320, 640],
      [360, 740],
      [844, 390],
      [390, 844],
    ]) {
      await p.setViewportSize({ width, height });
      assert.ok(
        await p.evaluate(
          () =>
            document.documentElement.scrollWidth <= innerWidth &&
            [...document.querySelectorAll('#coach button')]
              .filter((b) => b.offsetWidth)
              .every((b) => b.offsetHeight >= 44 && b.scrollWidth <= b.clientWidth),
        ),
        width + ' 화면',
      );
    }
    await scrub(0.8);
    await tap('beginMark');
    await scrub(0.4);
    await tap('finishMark');
    assert.match(await id('markMessage').textContent(), /시작보다/);
    await tap('beginMark');
    await tap('beginMark');
    await scrub(1.2);
    await tap('finishMark');
    await p.locator('#markedRanges button').last().tap();
    assert.equal(await id('markedRanges').locator('button').count(), 0);
    await scrub(0.4);
    await tap('beginMark');
    await scrub(1.2);
    await tap('finishMark');
    await p.locator('[data-label=balance]').tap();
    await tap('unknownMark');
    await tap('noMark');
    await p.locator('[data-label=excluded]').tap();
    await scrub(2);
    await tap('beginMark');
    await scrub(3);
    await tap('finishMark');
    await p.locator('[data-label=knees]').tap();
    assert.equal(await id('evaluate').isEnabled(), true);
    assert.equal(await p.evaluate(() => window.runs), undefined);
    assert.equal(analyzed, 0);
    assert.equal(await p.locator('#bands i').count(), 0);
    await mkdir('results/studio', { recursive: true });
    await id('coach').evaluate((e) => e.scrollIntoView({ block: 'center' }));
    await p.screenshot({ path: 'results/studio/' + engine.name() + '-coach.png' });
    await id('coach').screenshot({ path: 'results/studio/' + engine.name() + '-coach-card.png' });
    if (engine === chromium) {
      const before = await save();
      assert.equal(before.scores, undefined);
      assert.equal(before.labels.excluded.length, 1);
    }
    await tap('evaluate');
    await id('comparison').waitFor({ state: 'visible' });
    assert.equal(await p.evaluate(() => window.runs), 1);
    const rows = p.locator('#scoreRows section');
    assert.match(await rows.nth(0).textContent(), /일치 1 · 놓침 0 · 추가 0/);
    assert.match(await rows.nth(1).textContent(), /일치 0 · 놓침 0 · 추가 1/);
    await id('coach').evaluate((e) => e.scrollIntoView({ block: 'center' }));
    await p.screenshot({ path: 'results/studio/' + engine.name() + '-comparison.png' });
    await id('coach').screenshot({
      path: 'results/studio/' + engine.name() + '-comparison-card.png',
    });
    if (engine === chromium) {
      const result = await save();
      assert.equal(result.scores.knees.recall, 1);
      assert.equal(result.practice, true);
      assert.doesNotMatch(JSON.stringify(result), /\.mp4|points|blob:|fileName/);
    }
    await rows.last().locator('button').tap();
    assert.equal(await p.locator('[data-mode=balance]').getAttribute('aria-pressed'), 'true');
    await tap('autoMode');
    await tap('coachMode');
    await tap('practice');
    await id('beginMark').waitFor({ state: 'visible' });
    assert.equal(await id('evaluate').isEnabled(), false);
    assert.equal(await id('scoreRows').textContent(), '');
    await tap('unknownMark');
    await p.locator('[data-label=balance]').tap();
    await tap('unknownMark');
    await markAngle(p);
    await tap('evaluate');
    await id('angleResult').waitFor({ state: 'visible' });
    assert.match(await id('angleResult').textContent(), /90°와 90°/);
    assert.match(await id('angleResult').textContent(), /보류/);
    if (engine === chromium) {
      const { knee } = await save();
      assert.equal(knee.ai, null);
      assert.equal(knee.difference, 0);
      assert.deepEqual(knee.angles, [90, 90]);
      assert.equal(knee.view, 'front');
      assert.doesNotMatch(JSON.stringify(knee), /points|data:|blob:/);
    }
    assert.deepEqual(errors, []);
  },
);
