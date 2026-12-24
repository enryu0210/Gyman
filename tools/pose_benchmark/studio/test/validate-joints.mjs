// 검증 사진과 좌표는 Git에서 제외한 로컬 폴더에만 둔다. AI에는 관절 정답을 전달하지 않는다.
import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import { mkdir, readFile, writeFile } from 'node:fs/promises';
import { chromium } from 'playwright-core';
import { openStudio } from '../serve.mjs';

const hashes = JSON.parse(await readFile('checksums.json', 'utf8'));
async function checked(path) {
  const data = await readFile(path);
  assert.equal(createHash('sha256').update(data).digest('hex'), hashes[path], path);
  return data;
}

await checked('assets/rtm-s.onnx');
const raw = JSON.parse(await checked('data/truth.json'));
const photos = JSON.parse(await readFile('data/poses.json', 'utf8'));
assert.equal(new Set(photos.map((row) => row.id)).size, 49);
assert.equal(photos.length, 49);
const server = await openStudio();
const browser = await chromium.launch({ channel: 'chrome', headless: true });
try {
  const origin = 'http://127.0.0.1:' + server.address().port;
  const context = await browser.newContext({
    viewport: { width: 390, height: 844 },
    isMobile: true,
    hasTouch: true,
    serviceWorkers: 'block',
  });
  const blocked = [];
  await context.route('**/*', (route) => {
    const request = route.request();
    if (new URL(request.url()).origin !== origin || !['GET', 'HEAD'].includes(request.method())) {
      blocked.push(request.method());
      return route.abort();
    }
    return route.continue();
  });
  const page = await context.newPage();
  await page.goto(origin);
  const field = await page.evaluateHandle(() => {
    const field = document.createElement('input');
    field.type = 'file';
    return field;
  });
  const records = [];
  for (const row of photos) {
    const anno = raw.annotations.find((item) => item.image_id === row.id);
    const info = raw.images.find((image) => image.id === row.id);
    assert.equal(row.name, info.file_name);
    assert.deepEqual(row.size, [info.width, info.height]);
    assert.deepEqual(row.keypoints.flat(), anno.keypoints);
    assert.deepEqual(row.box, anno.bbox);
    const file = 'data/' + row.name;
    await checked(file);
    await field.asElement().setInputFiles(file);
    const [x, y, w, h] = row.box;
    // 보조 실험에서는 사람의 위치를 미리 알 때만 쓸 수 있는 여백 12.5%의 상자를 준다.
    const crop = [
      Math.max(0, Math.floor(x - w / 8)),
      Math.max(0, Math.floor(y - h / 8)),
      Math.min(row.size[0], Math.ceil(x + w * 1.125)),
      Math.min(row.size[1], Math.ceil(y + h * 1.125)),
    ];
    for (const [mode, rect] of [
      ['full', [0, 0, ...row.size]],
      ['box', crop],
    ]) {
      const output = await page.evaluate(
        async ({ field, rect }) => {
          const { analyzePhoto } = await import('/photo.js');
          const image = new Image();
          const url = URL.createObjectURL(field.files[0]);
          let jpeg;
          try {
            image.src = url;
            await image.decode();
            const [x, y, right, bottom] = rect;
            const canvas = document.createElement('canvas');
            canvas.width = right - x;
            canvas.height = bottom - y;
            canvas.getContext('2d').drawImage(image, -x, -y);
            jpeg = URL.createObjectURL(
              await new Promise((resolve) => canvas.toBlob(resolve, 'image/jpeg', 0.86)),
            );
            image.src = jpeg;
            await image.decode();
            return await analyzePhoto(image, AbortSignal.timeout(45000));
          } finally {
            URL.revokeObjectURL(url);
            if (jpeg) URL.revokeObjectURL(jpeg);
          }
        },
        { field, rect },
      );
      records.push({ id: row.id, mode, rect, output });
    }
    if (records.length % 20 === 0) console.log('검증 사진', records.length / 2);
  }
  assert.deepEqual(blocked, []);
  await mkdir('results/validation', { recursive: true });
  await writeFile('results/validation/joints.json', JSON.stringify(records));
  console.log('정답을 보지 않은 모델 출력', records.length, '건', browser.version());
} finally {
  await browser.close();
  server.close();
}
