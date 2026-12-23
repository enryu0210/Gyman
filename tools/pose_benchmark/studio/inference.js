import { createModel } from '/models.js';
import { measurePose, visible } from './motion.js';

const width = 192,
  height = 256;
const ctx = new OffscreenCanvas(width, height).getContext('2d', { willReadFrequently: true });
let model;
let previous;

async function infer(frame, t, region) {
  const scale = Math.min(width / region.width, height / region.height);
  const left = width / 2 - region.x * scale,
    top = height / 2 - region.y * scale;
  ctx.fillRect(0, 0, width, height);
  ctx.drawImage(frame, left, top, frame.width * scale, frame.height * scale);
  const points = await model.infer(ctx.canvas);
  const mapped = points.map(([x, y, s]) => [
    (x * width - left) / scale / frame.width,
    (y * height - top) / scale / frame.height,
    s,
  ]);
  return measurePose(t, mapped, frame.width / frame.height);
}

function follow(frame, pose) {
  // 머리와 발, 다음 프레임의 상하 이동을 위한 여백을 둔다. 원본과 추론 화면의 비율은 서로 다르다.
  const points = pose.points.filter(visible);
  const xs = points.map((p) => p[0] * frame.width),
    ys = points.map((p) => p[1] * frame.height);
  const x1 = Math.min(...xs),
    x2 = Math.max(...xs),
    y1 = Math.min(...ys),
    y2 = Math.max(...ys);
  return { x: (x1 + x2) / 2, y: (y1 + y2) / 2, width: (x2 - x1) * 1.55, height: (y2 - y1) * 1.55 };
}

async function estimate(frame, t, anchor) {
  const original = {
    x: frame.width / 2,
    y: frame.height / 2,
    width: frame.width,
    height: frame.height,
  };
  // 장면을 다시 볼 때는 직전 영상 끝의 좌표 대신 해당 장면의 위치를 사용한다.
  const last = anchor ?? previous;
  let result;
  if (last?.points && Math.abs(t - last.t) < 0.31) {
    result = await infer(frame, t, follow(frame, last));
  }
  if (!result?.points) {
    result = await infer(frame, t, original);
    if (result.points) {
      const close = await infer(frame, t, follow(frame, result));
      if (close.points) result = close;
    }
  }
  previous = result;
  return result;
}

self.onmessage = async ({ data: { frame, t, anchor } }) => {
  try {
    if (!model) model = await createModel('rtm-s');
    self.postMessage(frame ? await estimate(frame, t, anchor) : { ready: true });
  } catch {
    self.postMessage({
      error: frame
        ? '이 장면을 분석할 수 없습니다. 영상을 다시 선택해 주세요.'
        : '모델을 시작하지 못했습니다. 인터넷 연결 없이도 작동하는 로컬 서버와 최신 Chrome을 확인해 주세요.',
    });
  } finally {
    frame?.close();
  }
};
