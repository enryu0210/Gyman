import { test } from 'node:test';
import assert from 'node:assert/strict';
import { mkdir, readFile } from 'node:fs/promises';
import { chromium } from 'playwright-core';
import { openStudio } from '../serve.mjs';

async function verifyPng(page, withPose) {
  const download = page.waitForEvent('download');
  await page.locator('.download').nth(1).click();
  const png = await download;
  assert.match(png.suggestedFilename(), withPose ? /-pose\.png$/ : /\d\.\d\d\.png$/);
  const bytes = await readFile(await png.path());
  assert.deepEqual([bytes.readUInt32BE(16), bytes.readUInt32BE(20)], [720, 1280]);
  return bytes;
}

// 실제 렌더링과 좌표 표시가 함께 작동하는지 영상 자체와 뼈대가 있는 캔버스를 비교한다.
async function skeletonPixels(page) {
  return page.evaluate(() => {
    const canvas = document.getElementById('screen');
    const { data } = canvas.getContext('2d').getImageData(0, 0, canvas.width, canvas.height);
    let lime = 0;
    for (let i = 0; i < data.length; i += 4) {
      if (data[i] === 198 && data[i + 1] === 255 && data[i + 2] === 0) lime++;
    }
    return lime;
  });
}

async function inputBlankVideo(page) {
  // 실제 회원 영상을 쓰지 않고 움직임과 인물이 없는 브라우저 녹화 파일을 만든다.
  await page.evaluate(async () => {
    const canvas = document.createElement('canvas');
    canvas.width = 360;
    canvas.height = 640;
    const ctx = canvas.getContext('2d');
    const stream = canvas.captureStream(10);
    const recorder = new MediaRecorder(stream, { mimeType: 'video/webm;codecs=vp8' });
    const data = new Promise((resolve) => {
      recorder.ondataavailable = (e) => resolve(e.data);
    });
    recorder.start();
    for (let i = 0; i < 10; i++) {
      ctx.fillStyle = 'rgb(' + i + ',0,0)';
      ctx.fillRect(0, 0, 360, 640);
      await new Promise((resolve) => setTimeout(resolve, 100));
    }
    recorder.stop();
    const files = new DataTransfer();
    files.items.add(new File([await data], 'empty.webm', { type: 'video/webm' }));
    stream.getTracks().forEach((track) => track.stop());
    const input = document.getElementById('file');
    input.files = files.files;
    input.dispatchEvent(new Event('change'));
  });
}

test(
  '웹에서 RTMPose-S 실행, 장면 이동·저장, 로컬 파일 교체와 예외 처리',
  { timeout: 150000 },
  async (t) => {
    const server = await openStudio();
    t.after(() => server.close());
    const url = 'http://127.0.0.1:' + server.address().port;
    const browser = await chromium.launch({ executablePath: process.env.CHROME_EXECUTABLE });
    t.after(() => browser.close());
    const page = await browser.newPage({
      acceptDownloads: true,
      viewport: { width: 1440, height: 900 },
    });
    const failures = [];
    page.on('pageerror', (err) => failures.push(err.message));
    page.on('console', (m) => {
      if (m.type() === 'error') failures.push(m.text());
    });
    page.context().on('request', (req) => {
      if (req.url().startsWith('blob:')) return;
      if (req.method() !== 'GET' || new URL(req.url()).origin !== url)
        failures.push('예상하지 못한 요청');
    });
    const get = (id) => page.locator('#' + id);
    async function completed() {
      await page.waitForFunction(
        () =>
          !document.querySelector('.controls').disabled ||
          !document.querySelector('.notice').hidden,
        null,
        { timeout: 60000 },
      );
      assert.equal(await get('problem').isVisible(), false, await get('problem').textContent());
    }
    async function at(time) {
      await page.waitForFunction((t) => {
        const video = document.querySelector('video');
        return video.paused && !video.seeking && Math.abs(video.currentTime - t) < 0.015;
      }, time);
    }
    const start = Date.now();
    await page.goto(url);
    await completed();
    const elapsed = (Date.now() - start) / 1000;
    const times = await page.locator('.timestamp').allTextContents();
    console.log('Chromium', browser.version(), '예시 분석', elapsed, '초', times);
    assert.equal(times.length, 3);
    // 약 2초, 7초, 12초에 각각 앉는 공개 클립이다. 특정 브라우저의 소수점 값에 맞춰 고정하지 않는다.
    const seconds = times.map((value) => Number(value.split(':')[1]));
    seconds.forEach((time, i) => assert.ok(Math.abs(time - (2 + 5 * i)) < 0.4));
    await at(seconds[0]);
    await mkdir('results/studio', { recursive: true });
    for (const [width, height] of [
      [1440, 900],
      [1280, 720],
      [390, 844],
      [320, 720],
    ]) {
      await page.setViewportSize({ width, height });
      await page.evaluate(
        () => new Promise((resolve) => requestAnimationFrame(() => requestAnimationFrame(resolve))),
      );
      assert.ok(
        await page.evaluate(() => document.documentElement.scrollWidth <= window.innerWidth),
      );
      await page.screenshot({ path: 'results/studio/web-' + width + '.png', fullPage: true });
    }
    const jumps = page.locator('.jump');
    // 모바일 목록 아래쪽에서도 선택한 장면이 재생 영역에 다시 보여야 한다.
    await jumps.last().click();
    await at(seconds[2]);
    assert.ok(await get('player').evaluate((node) => node.getBoundingClientRect().top >= -1));
    await page.setViewportSize({ width: 1280, height: 820 });
    for (const index of [2, 0, 1]) {
      await jumps.nth(index).click();
      await at(seconds[index]);
      assert.equal(await jumps.nth(index).getAttribute('aria-pressed'), 'true');
      assert.equal(await get('now').textContent(), times[index]);
      assert.ok((await skeletonPixels(page)) > 300);
    }
    const posePng = await verifyPng(page, true);
    await get('overlay').uncheck();
    const plainPng = await verifyPng(page, false);
    assert.equal(await skeletonPixels(page), 0);
    assert.notDeepEqual(plainPng, posePng);
    await get('overlay').check();
    await get('prev').click();
    await at(seconds[1] - 0.2);
    await get('next').click();
    await at(seconds[1]);
    await get('rate').selectOption('.5');
    await get('toggle').click();
    await page.waitForFunction(
      (time) => document.querySelector('video').currentTime > time + 0.25,
      seconds[1],
    );
    await get('toggle').click();
    assert.ok(await get('video').evaluate((v) => v.paused && v.playbackRate === 0.5));
    for (const id of ['graphTime', 'scrub']) {
      await get(id).focus();
      await page.keyboard.press('Home');
      await at(0);
      await page.keyboard.press('End');
      await at(13);
    }
    await get('expand').click();
    await page.waitForFunction(() => !!document.fullscreenElement);
    await get('expand').click();
    await page.waitForFunction(() => !document.fullscreenElement);

    // 업로드 경로 없이 파일 선택 입력을 통해 같은 클립을 다시 분석한다.
    await get('file').setInputFiles('data/pose_squats.mp4');
    await completed();
    assert.deepEqual(await page.locator('.timestamp').allTextContents(), times);
    assert.ok(await get('video').evaluate((v) => v.src.startsWith('blob:')));
    await get('demo').click();
    await page.waitForFunction(
      () => Number.parseFloat(document.querySelector('#percent').textContent) > 0,
    );
    await get('stop').click();
    assert.equal(await get('inspector').isVisible(), false);
    assert.equal(await get('valueA').textContent(), '');
    assert.equal(await get('list').locator('button').count(), 0);
    assert.match(await get('problem').textContent(), /중지/);
    await get('file').setInputFiles({
      name: 'invalid.mp4',
      mimeType: 'video/mp4',
      buffer: Buffer.from('no video'),
    });
    await page.waitForFunction(() =>
      document.querySelector('#problem').textContent.includes('읽을 수 없'),
    );
    await inputBlankVideo(page);
    await completed();
    assert.equal(await get('inspector').isVisible(), false);
    assert.equal(await get('switchChart').isVisible(), false);
    assert.equal(await page.locator('.jump').count(), 0);
    assert.match(await get('summary').textContent(), /전신을 찾지/);
    assert.equal(await skeletonPixels(page), 0);
    assert.deepEqual(failures, []);
    assert.equal((await fetch(url + '/assets/other.onnx')).status, 404);
    assert.equal((await fetch(url + '/', { method: 'POST' })).status, 403);
  },
);
