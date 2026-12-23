import { canvas, createModel } from './models.js';

// 사람 영역을 이미 찾았다고 가정해 모든 후보에 같은 영역과 여백을 준다.
// 측정 대상인 어깨나 골반 각도는 인물 중심을 정하는 데 쓰지 않는다.
const width = 750;
const height = 1000;

function photoInput(image, row, raw) {
  // 보조 시험에서는 정답 상자 없이 원본 전체를 보존해 화면 가장자리의 인물도 포함한다.
  const [x, y, w, h] = raw ? [0, 0, image.width, image.height] : row.box;
  const scale = Math.min(width / w, height / h) / (raw ? 1 : 1.25);
  const dx = width / 2 - (x + w / 2) * scale;
  const dy = height / 2 - (y + h / 2) * scale;
  const ctx = canvas(width, height);
  ctx.fillRect(0, 0, width, height);
  ctx.drawImage(image, dx, dy, image.width * scale, image.height * scale);
  return {
    frame: ctx.canvas,
    truth: row.keypoints.map(([x, y, v]) => [x * scale + dx, y * scale + dy, v]),
    span: Math.max(row.box[2], row.box[3]) * scale,
  };
}

// 원본과 자세가 같은 조건들이다. 회전이나 실제 동작 변화는 추가하지 않는다.
async function variants(base) {
  const adjusted = { base };
  for (const [name, shift, zoom, light] of [
    ['move3', 3, 1, 1],
    ['move14', 14, 1, 1],
    ['zoom', 0, 1.03, 1],
    ['brightness', 0, 1, 1.08],
  ]) {
    const c = canvas(width, height);
    c.fillRect(0, 0, width, height);
    c.filter = 'brightness(' + light + ')';
    c.drawImage(
      base,
      (width * (1 - zoom)) / 2 + shift,
      (height * (1 - zoom)) / 2,
      width * zoom,
      height * zoom,
    );
    adjusted[name] = c.canvas;
  }
  const jpg = await createImageBitmap(
    await new Promise((resolve) => base.toBlob(resolve, 'image/jpeg', 0.6)),
  );
  const copy = canvas(width, height);
  copy.drawImage(jpg, 0, 0);
  jpg.close();
  adjusted.jpeg = copy.canvas;
  return adjusted;
}

// 인물 검출기가 따로 없는 RTMPose를 위해 같은 모델의 첫 예측으로만 관심 영역을 정한다.
// 정답 좌표와 인물 상자는 이 과정에 전달하지 않는다. 두 번의 추론과 화면 변환을 모두 잰다.
async function refit(model, image) {
  const first = await model.infer(image);
  if (!first) return null;
  const xs = first.map(([x]) => x * width);
  const ys = first.map(([, y]) => y * height);
  const w = Math.max(...xs) - Math.min(...xs);
  const h = Math.max(...ys) - Math.min(...ys);
  if (w <= 0 || h <= 0) return first;
  // 관절점만으로는 머리와 발끝이 잘리므로 40% 여백을 둔다.
  const scale = Math.min(width / w, height / h) / 1.4;
  const dx = width / 2 - (Math.min(...xs) + w / 2) * scale;
  const dy = height / 2 - (Math.min(...ys) + h / 2) * scale;
  const crop = canvas(width, height);
  crop.fillRect(0, 0, width, height);
  crop.drawImage(image, dx, dy, width * scale, height * scale);
  const refined = await model.infer(crop.canvas);
  crop.canvas.width = 0;
  return (
    refined?.map(([x, y, s]) => [(x - dx / width) / scale, (y - dy / height) / scale, s]) ?? first
  );
}

async function measurePhotos(model, rows, quick, raw, auto) {
  const photos = [];
  for (const row of rows) {
    const img = new Image();
    img.src = '/data/' + row.name;
    await img.decode();
    if (img.width !== row.size[0] || img.height !== row.size[1])
      throw Error('정답과 이미지 크기가 다릅니다.');
    const { frame, truth, span } = photoInput(img, row, raw);
    if (!photos.length) {
      for (let i = 0; i < 4; i++) await model.infer(frame);
    }
    const samples = {};
    for (const [name, source] of Object.entries(quick ? { base: frame } : await variants(frame))) {
      const start = performance.now();
      const points = auto ? await refit(model, source) : await model.infer(source);
      samples[name] = { points, ms: performance.now() - start };
      if (source !== frame) source.width = 0;
    }
    frame.width = 0;
    photos.push({ id: row.id, truth, span, samples });
  }
  return photos;
}

function onReady(el, event) {
  return new Promise((resolve, reject) => {
    el.addEventListener(event, resolve, { once: true });
    el.onerror = () => reject(Error('시험 영상 디코딩 실패'));
  });
}

async function measureSquats(model, quick, long) {
  const video = document.createElement('video');
  video.muted = true;
  video.preload = 'auto';
  const ready = onReady(video, 'loadeddata');
  video.src = '/data/pose_squats.mp4';
  await ready;
  // 사람이 한 명인 세로 영상이다. 좌우에 검은 여백을 넣고 화면을 고정한다.
  const ctx = canvas(480, 640);
  ctx.fillRect(0, 0, 480, 640);
  const w = (video.videoWidth * 640) / video.videoHeight;
  await model.video?.();
  const frames = [];
  for (let i = 0; i < (quick ? 3 : long ? 600 : 65); i++) {
    const t = 0.05 + i / 5;
    const t0 = performance.now();
    const seek = onReady(video, 'seeked');
    // 장시간 부하는 13초 클립을 되감아 재현한다. 추적기의 시계는 단조 증가해야 한다.
    video.currentTime = 0.05 + (i % 65) / 5;
    await seek;
    ctx.drawImage(video, (480 - w) / 2, 0, w, 640);
    const t1 = performance.now();
    const points = await model.infer(ctx.canvas, t * 1000);
    frames.push({ t, points, seekMs: t1 - t0, ms: performance.now() - t1 });
  }
  return frames;
}

export async function measure({ name, quick, videoOnly, raw, long, auto }) {
  const rows = await (await fetch('/data/poses.json')).json();
  const start = performance.now();
  const model = await createModel(name);
  const initMs = performance.now() - start;
  const photos = await measurePhotos(
    model,
    quick || videoOnly ? rows.slice(0, 2) : rows,
    quick || videoOnly || (raw && !auto),
    raw,
    auto,
  );
  const frames = raw ? [] : await measureSquats(model, quick, long);
  return { name, initMs, photos, frames };
}
