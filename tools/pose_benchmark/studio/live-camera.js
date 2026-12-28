import { waitFor } from './analysis.js';
import { createTracker } from './tracking.js';
import { createStability } from './live-stability.js';
import { visible } from './motion.js';
import { alignment, referenceFor, drawReference } from './live-reference.js';

// 권한 창을 닫지 않아도 대기는 끝낸다. 뒤늦게 허용된 스트림도 즉시 반환해야 한다.
async function openCamera(signal, update) {
  let expired = false,
    timer,
    abort;
  try {
    const result = navigator.mediaDevices
      .getUserMedia({
        audio: false,
        video: {
          facingMode: { ideal: 'environment' },
          width: { ideal: 1280 },
          height: { ideal: 960 },
        },
      })
      .then((stream) => {
        if (expired || signal.aborted) {
          for (const track of stream.getTracks()) track.stop();
          throw Error('중단된 촬영');
        }
        return stream;
      });
    return await Promise.race([
      result,
      new Promise((_, reject) => {
        abort = () => reject(signal.reason);
        timer = setTimeout(() => reject(Error('카메라 연결 지연')), 30000);
        signal.addEventListener('abort', abort, { once: true });
      }),
    ]);
  } catch (error) {
    if (!signal.aborted) update(error.name === 'NotAllowedError' ? 'denied' : 'unavailable', 0);
    throw error;
  } finally {
    expired = true;
    clearTimeout(timer);
    if (abort) signal.removeEventListener('abort', abort);
  }
}

function nextFrame(video, last, signal) {
  // 화면 새로고침 횟수가 아닌 새 영상 프레임만 센다. 오래된 추론을 줄 세우지 않는다.
  signal.throwIfAborted();
  return new Promise((resolve, reject) => {
    const modern = !!video.requestVideoFrameCallback;
    let id;
    const timer = setTimeout(() => finish(false), 5000);
    const abort = () => finish(false);
    function finish(frame) {
      clearTimeout(timer);
      signal.removeEventListener('abort', abort);
      if (modern) video.cancelVideoFrameCallback(id);
      else cancelAnimationFrame(id);
      if (frame) resolve(frame);
      else reject(Error('카메라 프레임 중단'));
    }
    function read(now, meta) {
      const time = meta?.mediaTime ?? video.currentTime;
      if (video.readyState >= 2 && time !== last?.time && (!last || now - last.now >= 150)) {
        finish({ time, now });
      } else request();
    }
    function request() {
      id = modern ? video.requestVideoFrameCallback(read) : requestAnimationFrame(read);
    }
    signal.addEventListener('abort', abort, { once: true });
    request();
  });
}

const bones = [
  [5, 6],
  [5, 7],
  [7, 9],
  [6, 8],
  [8, 10],
  [5, 11],
  [6, 12],
  [11, 12],
  [11, 13],
  [13, 15],
  [12, 14],
  [14, 16],
];

function overlay(canvas, points, stage, target) {
  const ctx = canvas.getContext('2d');
  const { width: w, height: h } = canvas;
  const unit = Math.min(w, h) / 360;
  ctx.clearRect(0, 0, w, h);
  drawReference(ctx, target, w, h, unit);
  const color = stage === 'steady' ? '#ceff00' : stage === 'moving' ? '#ffb74a' : '#ffffff';
  ctx.lineWidth = unit * 2.5;
  ctx.strokeStyle = color;
  ctx.lineCap = 'round';
  for (const x of [1, -1])
    for (const y of [1, -1]) {
      const a = x === 1 ? w * 0.045 : w * 0.955;
      const b = y === 1 ? h * 0.045 : h * 0.955;
      ctx.beginPath();
      ctx.moveTo(a + x * 20 * unit, b);
      ctx.lineTo(a, b);
      ctx.lineTo(a, b + y * 20 * unit);
      ctx.stroke();
    }
  if (!['moving', 'steady', 'direction', 'closer', 'center', 'stand', 'margin',
    'nearer', 'farther', 'up', 'down', 'left', 'right'].includes(stage))
    return;
  ctx.shadowColor = '#101316';
  ctx.shadowBlur = 3 * unit;
  for (const [i, j] of bones) {
    const a = points[i],
      b = points[j];
    if (!visible(a) || !visible(b)) continue;
    ctx.beginPath();
    ctx.moveTo(a[0] * w, a[1] * h);
    ctx.lineTo(b[0] * w, b[1] * h);
    ctx.stroke();
  }
  ctx.fillStyle = color;
  for (const point of points.slice(5).filter(visible)) {
    ctx.beginPath();
    ctx.arc(point[0] * w, point[1] * h, 4 * unit, 0, 2 * Math.PI);
    ctx.fill();
  }
  ctx.shadowBlur = 0;
}

async function inspect(video, mask, view, update, signal, worker, options) {
  const call = (pixels) =>
    waitFor(worker, 'message', signal, () =>
      worker.postMessage({ pixels, parallel: false }, pixels ? [pixels.buffer] : []),
    );
  await call();
  let target;
  try {
    target = await referenceFor(options.previous, view, call, signal);
  } catch (error) {
    if (!signal.aborted) update('referenceInvalid', 0);
    throw error;
  }
  const { size: side, quality } = options;
  const sample = document.createElement('canvas');
  sample.width = sample.height = side;
  const pixels = sample.getContext('2d', { willReadFrequently: true });
  const frame = document.createElement('canvas');
  const ctx = frame.getContext('2d', { alpha: false });
  let last,
    tracker,
    stability,
    size,
    checkedAt = -Infinity,
    multiple = false;
  for (;;) {
    const stamp = await nextFrame(video, last, signal);
    const width = video.videoWidth,
      height = video.videoHeight;
    if (!width || !height) throw Error('카메라 크기 확인 실패');
    const dimensions = width + 'x' + height;
    if (size !== dimensions) {
      // 회전 전 좌표와 회전 후 좌표가 하나의 정지 구간으로 이어지지 않게 한다.
      size = dimensions;
      const scale = Math.min(1, 1600 / Math.max(width, height));
      mask.width = frame.width = Math.round(width * scale);
      mask.height = frame.height = Math.round(height * scale);
      tracker = createTracker(frame, call);
      stability = createStability(view);
      checkedAt = -Infinity;
    }
    if (last && (stamp.time <= last.time || stamp.time - last.time > 0.5)) stability.reset('body');
    last = stamp;
    ctx.drawImage(video, 0, 0, frame.width, frame.height);
    // 이전에 통과한 프레임으로 촬영하지 않도록 현재 프레임의 화질을 먼저 확인한다.
    pixels.drawImage(frame, 0, 0, side, side);
    const issue = quality(new Uint8Array(pixels.getImageData(0, 0, side, side).data.buffer));
    if (issue !== 'ok') {
      stability.reset(issue);
      overlay(mask, [], issue, target);
      update(issue, 0);
      continue;
    }
    const points = await tracker.fullFrame();
    // 휴대폰 부담을 줄이되 실제로 촬영할 프레임은 반드시 좌우 영역을 재확인한다.
    if (stamp.now - checkedAt >= 650) {
      multiple = await tracker.hasPair();
      checkedAt = stamp.now;
    }
    let state = stability.sample(points, width / height, stamp.now, multiple, target && alignment(target, points));
    if (state.capture && checkedAt !== stamp.now && (await tracker.hasPair())) {
      stability = createStability(view);
      multiple = true;
      state = stability.reset('multiple');
    }
    signal.throwIfAborted();
    if (video.videoWidth !== width || video.videoHeight !== height) continue;
    overlay(mask, points, state.stage, target);
    if (state.capture) {
      // 사진은 판정한 바로 그 프레임에서 만든다. 안내선과 다음 순간의 움직임은 들어가지 않는다.
      video.pause();
      const blob = await new Promise((resolve) => frame.toBlob(resolve, 'image/jpeg', 0.86));
      if (!blob || blob.type !== 'image/jpeg' || blob.size > 5 * 1024 * 1024)
        throw Error('사진 변환 실패');
      const bytes = new Uint8Array(await blob.arrayBuffer());
      signal.throwIfAborted();
      return bytes;
    }
    update(state.stage, state.elapsed);
  }
}

export async function capturePhoto(host, view, update, job, interrupt, options) {
  const { signal } = job;
  signal.throwIfAborted();
  const video = document.createElement('video');
  const mask = document.createElement('canvas');
  video.muted = video.playsInline = true;
  host.style.cssText =
    'position:relative;width:100%;height:100%;overflow:hidden;pointer-events:none';
  video.style.cssText = mask.style.cssText =
    'position:absolute;inset:0;width:100%;height:100%;object-fit:contain';
  host.replaceChildren(video, mask);
  let worker, stream, timer;
  function close() {
    clearTimeout(timer);
    worker?.terminate();
    for (const track of stream?.getTracks() ?? []) track.stop();
    video.pause();
    video.srcObject = null;
    host.replaceChildren();
  }
  signal.addEventListener('abort', close, { once: true });
  try {
    stream = await openCamera(signal, update);
    signal.throwIfAborted();
    for (const track of stream.getVideoTracks()) {
      track.addEventListener('ended', interrupt, { signal });
      track.addEventListener('mute', interrupt, { signal });
    }
    update('loading', 0);
    timer = setTimeout(interrupt, 10000);
    video.srcObject = stream;
    await video.play();
    clearTimeout(timer);
    signal.throwIfAborted();
    worker = new Worker(new URL('./inference.js', import.meta.url), { type: 'module' });
    return await inspect(video, mask, view, update, signal, worker, options);
  } finally {
    signal.removeEventListener('abort', close);
    close();
  }
}
