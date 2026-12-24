import { chromium } from 'playwright-core';
import { createHash } from 'node:crypto';
import { readFile } from 'node:fs/promises';
import assert from 'node:assert/strict';
import { openStudio } from '../serve.mjs';

// 동일인의 두 촬영 방향에서 수치 표시를 보류하는 조건을 점검한다. 실제 각도의 정답은 없다.
const samples = JSON.parse(
  await readFile(new URL('./squats.json', import.meta.url), 'utf8'),
).filter(({ name }) => /^(front|side)\d+$/.test(name));
const server = await openStudio();
const browser = await chromium.launch({ channel: 'chrome' });
try {
  const origin = 'http://127.0.0.1:' + server.address().port;
  const page = await browser.newPage({
    isMobile: true,
    hasTouch: true,
    viewport: { width: 390, height: 844 },
  });
  await page.route('**/*', (route) => {
    const target = new URL(route.request().url());
    if (target.origin !== origin || !['GET', 'HEAD'].includes(route.request().method()))
      return route.abort();
    return route.continue();
  });
  await page.goto(origin);
  const input = await page.evaluateHandle(() => {
    const field = document.createElement('input');
    field.type = 'file';
    return field;
  });
  const outcomes = [];
  for (const { name, sha256 } of samples) {
    const file = 'results/validation/' + name + '.mp4';
    assert.equal(
      createHash('sha256')
        .update(await readFile(file))
        .digest('hex'),
      sha256,
    );
    await input.asElement().setInputFiles(file);
    // 같은 0.25초 장면에서 좌우 여백만 줄여 촬영 구도가 달라질 때의 민감도를 살핀다.
    for (const fraction of [1, 0.5]) {
      const result = await page.evaluate(
        async ({ field, fraction }) => {
          const { analyzePhoto } = await import('/photo.js');
          const { waitFor, loadVideo, seek } = await import('/analysis.js');
          const signal = AbortSignal.timeout(45000);
          const video = document.createElement('video');
          video.muted = true;
          video.playsInline = true;
          const url = URL.createObjectURL(field.files[0]);
          let still;
          try {
            await loadVideo(video, url, signal);
            await seek(video, 0.25, signal);
            const canvas = document.createElement('canvas');
            canvas.width = Math.round(video.videoWidth * fraction);
            canvas.height = video.videoHeight;
            canvas
              .getContext('2d')
              .drawImage(video, Math.round((canvas.width - video.videoWidth) / 2), 0);
            still = URL.createObjectURL(
              await new Promise((resolve) => canvas.toBlob(resolve, 'image/jpeg', 0.86)),
            );
            const image = new Image();
            await waitFor(image, 'load', signal, () => {
              image.src = still;
            });
            const data = await analyzePhoto(image, signal);
            if (data.status !== 'ok') return data.status;
            // 앱의 각도 계산도 두 점의 수평 간격이 화면 폭의 5% 미만이면 중단한다.
            return [0, 2].every((i) => Math.abs(data.points[i][0] - data.points[i + 1][0]) >= 0.05)
              ? 'ok'
              : 'retry';
          } finally {
            video.removeAttribute('src');
            video.load();
            URL.revokeObjectURL(url);
            if (still) URL.revokeObjectURL(still);
          }
        },
        { field: input, fraction },
      );
      outcomes.push({ name, result, fraction });
      console.log(name, fraction, result);
    }
  }
  assert.equal(samples.length, 14);
  for (const fraction of [1, 0.5]) {
    const visible = (type) =>
      outcomes.filter(
        (x) => x.fraction === fraction && x.name.startsWith(type) && x.result === 'ok',
      ).length;
    console.log('가로 폭', fraction, '정면 표시', visible('front'), '측면 표시', visible('side'));
    assert.ok(visible('front') > 0);
    assert.equal(visible('side'), 0);
  }
} finally {
  await browser.close();
  server.close();
}
