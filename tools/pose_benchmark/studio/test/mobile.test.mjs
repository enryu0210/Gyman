import { test } from 'node:test';
import assert from 'node:assert/strict';
import { mkdir } from 'node:fs/promises';
import { chromium, webkit } from 'playwright-core';
import { openStudio } from '../serve.mjs';

// 실기기 없이도 휴대폰 크기에서 파일 선택, 터치, 화면 회전과 재생 위치를 함께 검증한다.
// WebKit은 기본 Chromium만 설치한 환경과 구분해 필요할 때 별도로 실행한다.
const engine = process.env.STUDIO_WEBKIT === '1' ? webkit : chromium;

// Windows용 WebKit은 같은 MP4도 파일로 열면 재생을 거절할 수 있다.
// 앱과 독립된 비디오 요소로 확인한 미지원 오류만 따로 보고한다.
async function rejectsLocalMp4(page) {
  if (engine !== webkit || process.platform !== 'win32') return false;
  return page.evaluate(async () => {
    const source = await (await fetch('/example.mp4')).blob();
    const url = URL.createObjectURL(source);
    const video = document.createElement('video');
    try {
      return await new Promise((resolve) => {
        video.onloadeddata = () => resolve(false);
        video.onerror = () => resolve(video.error.code === 4);
        video.src = url;
      });
    } finally {
      URL.revokeObjectURL(url);
    }
  });
}
test(
  '휴대폰 웹에서 네 항목을 바꾸고 같은 스쿼트의 서기와 최저점을 비교한다',
  { timeout: 145000 },
  async (t) => {
    const server = await openStudio();
    t.after(() => server.close());
    const url = 'http://127.0.0.1:' + server.address().port;
    const browser = await engine.launch(
      engine === chromium ? { executablePath: process.env.CHROME_EXECUTABLE } : {},
    );
    t.after(() => browser.close());
    const page = await browser.newPage({
      viewport: { width: 390, height: 844 },
      isMobile: true,
      hasTouch: true,
      deviceScaleFactor: 2,
      locale: 'ko-KR',
    });
    const errors = [],
      requests = [];
    page.on('pageerror', (e) => errors.push(e.message));
    page.context().on('request', (req) => {
      if (req.url().startsWith('blob:')) return;
      if (!['GET', 'HEAD'].includes(req.method()) || new URL(req.url()).origin !== url)
        errors.push('외부 또는 쓰기 요청');
      requests.push(new URL(req.url()).pathname);
    });
    const id = (name) => page.locator('#' + name);
    const choose = (mode) => page.locator('[data-mode="' + mode + '"]');
    const time = () => id('video').evaluate((v) => v.currentTime);
    const settle = () =>
      page.waitForFunction(
        () => !document.querySelector('#video').seeking && document.querySelector('#video').paused,
      );
    const read = () => page.locator('.values strong').allTextContents();
    const tap = async (name) => {
      await id(name).tap();
      await settle();
    };
    const snapshot = async (name) => {
      await page.waitForTimeout(220);
      await page.screenshot({ path: 'results/studio/' + engine.name() + '-' + name + '.png' });
    };
    await mkdir('results/studio', { recursive: true });
    await page.goto(url);
    await page.waitForFunction(
      () =>
        !document.querySelector('.controls').disabled || !document.querySelector('.notice').hidden,
      null,
      { timeout: 90000 },
    );
    assert.equal(
      await id('problem').isVisible(),
      false,
      (await id('problem').textContent()) + errors.join(' '),
    );
    assert.equal(await id('inspector').isVisible(), true);
    const first = await time();
    const firstLabel = await id('now').textContent();
    assert.ok(first > 1.6 && first < 2.4);
    const firstKnees = await read();
    assert.equal(firstKnees.length, 2);
    for (const value of firstKnees) assert.match(value, /^\d+°$/);
    assert.match(await id('subA').textContent(), /고관절 \d+°/);
    const modelLoads = requests.filter((name) => name.endsWith('.onnx')).length;
    assert.ok(modelLoads >= 1);
    for (const mode of ['angles', 'knees', 'torso', 'balance']) {
      await choose(mode).tap();
      assert.equal(
        await id('chartTitle').textContent(),
        mode === 'angles' ? '무릎 각도' : await choose(mode).textContent(),
      );
      assert.equal(await choose(mode).getAttribute('aria-pressed'), 'true');
      assert.equal(await id('now').textContent(), firstLabel);
      for (const value of await read()) assert.match(value, mode === 'knees' ? /\d+%$/ : /^\d+°$/);
      assert.ok(
        await id('guides').evaluate((c) => {
          const data = c.getContext('2d').getImageData(0, 0, c.width, c.height).data;
          return data.some((v) => v !== 0);
        }),
      );
      console.log(engine.name(), mode, await read(), await id('reading').textContent());
      await snapshot(mode);
    }
    assert.match(await id('reading').textContent(), /체중/);
    await id('switchChart').tap();
    assert.equal(await id('chartTitle').textContent(), '골반 높이');
    await id('switchChart').tap();
    assert.equal(await id('chartTitle').textContent(), '좌우 균형');
    await page.evaluate(() => window.scrollTo(0, 0));
    await id('overlay').tap();
    assert.equal(
      await id('guides').evaluate((c) =>
        c
          .getContext('2d')
          .getImageData(0, 0, c.width, c.height)
          .data.some((v) => v !== 0),
      ),
      false,
    );
    await id('overlay').tap();
    await choose('knees').tap();
    await tap('standing');
    assert.ok((await time()) < first);
    assert.deepEqual(await read(), ['0%', '0%']);
    await tap('bottom');
    assert.equal(await id('now').textContent(), firstLabel);
    assert.ok(Math.abs((await time()) - first) < 0.05);
    await tap('later');
    assert.match(await id('bottom').textContent(), /2 \/ 3/);
    const second = await time();
    const secondLabel = await id('now').textContent();
    assert.ok(second > 6.4 && second < 7.4);
    await tap('standing');
    assert.ok((await time()) > first && (await time()) < second);
    assert.deepEqual(await read(), ['0%', '0%']);
    await tap('bottom');
    await tap('later');
    assert.equal(await id('later').isDisabled(), true);
    await tap('earlier');
    assert.equal(await id('now').textContent(), secondLabel);
    assert.ok(Math.abs((await time()) - second) < 0.05);
    await choose('torso').tap();
    await tap('standing');
    const [now, standing] = await read();
    assert.equal(now, standing);
    await tap('bottom');
    assert.equal((await read())[1], standing);
    await tap('earlier');
    await choose('angles').tap();
    assert.deepEqual(await read(), firstKnees);
    assert.equal(await id('earlier').isDisabled(), true);
    await page.locator('#inspector > details summary').tap();
    assert.equal(await id('method').isVisible(), true);
    await page.locator('#inspector > details summary').tap();
    for (const [width, height] of [
      [320, 640],
      [360, 740],
      [375, 667],
      [390, 844],
      [412, 915],
      [844, 390],
    ]) {
      await page.setViewportSize({ width, height });
      await page.evaluate(
        () => new Promise((resolve) => requestAnimationFrame(() => requestAnimationFrame(resolve))),
      );
      const result = await page.evaluate(() => {
        const bounds = (selector) => document.querySelector(selector).getBoundingClientRect();
        const targets = document.querySelectorAll(
          '[data-mode],#compare button,.buttons button,#choose,#overlay,.download',
        );
        return {
          fits: document.documentElement.scrollWidth <= innerWidth,
          touch: [...targets].every(
            (e) => e.getBoundingClientRect().height >= 44 && e.getBoundingClientRect().width >= 44,
          ),
          visible: bounds('#valueA').bottom - bounds('#stage').top < innerHeight,
          canvas: Math.abs(bounds('#guides').width - bounds('#screen').width) < 1,
        };
      });
      assert.ok(result.fits && result.touch && result.canvas, width + ' ' + JSON.stringify(result));
      assert.ok(result.visible);
      if (width === 844) {
        await id('player').evaluate((e) => e.scrollIntoView({ block: 'start' }));
        await snapshot('landscape');
        assert.ok(
          await id('compare').evaluate((e) => e.getBoundingClientRect().bottom <= innerHeight),
        );
      }
    }
    await id('graphTime').tap();
    await settle();
    assert.ok(Math.abs((await time()) - 6.5) < 0.25);
    assert.equal(requests.filter((name) => name.endsWith('.onnx')).length, modelLoads);
    // 예시와 같은 공개 파일을 다시 열어도 이전 그래프나 비교 기준이 남으면 안 된다.
    const unsupported = await rejectsLocalMp4(page);
    await page.setViewportSize({ width: 320, height: 640 });
    await id('file').setInputFiles('data/pose_squats.mp4');
    await id('demo').waitFor({ state: 'visible' });
    assert.equal(await id('inspector').isVisible(), false);
    if (unsupported) {
      await id('problem').waitFor({ state: 'visible' });
      assert.match(await id('problem').textContent(), /다른 브라우저/);
      assert.equal(await id('list').locator('button').count(), 0);
      assert.ok(await id('reset').isVisible());
      assert.ok(await id('problem').evaluate((e) => e.getBoundingClientRect().top >= 0));
      await snapshot('file-error');
    }
    await t.test(
      '선택한 MP4를 브라우저 안에서 다시 분석한다',
      {
        skip: unsupported && 'Windows WebKit 비디오 요소가 로컬 MP4 재생을 거절함 (오류 4)',
      },
      async () => {
        await id('inspector').waitFor({ state: 'visible', timeout: 80000 });
        assert.equal(await id('count').textContent(), '3');
        assert.ok(await id('video').evaluate((v) => v.src.startsWith('blob:')));
        await choose('knees').tap();
        await tap('standing');
        assert.deepEqual(await read(), ['0%', '0%']);
      },
    );
    assert.ok(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth));
    assert.deepEqual(errors, []);
  },
);
