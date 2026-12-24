import { measurePose, visible } from './motion.js';

// 휴대폰 브라우저 중에는 워커에서 캔버스를 만들지 못하는 경우가 있다.
// 화면에서 192×256으로 줄인 뒤 픽셀 버퍼의 소유권만 워커에 넘긴다.
export function createTracker(video, inferPixels) {
  const width = 192,
    height = 256;
  const input = document.createElement('canvas');
  input.width = width;
  input.height = height;
  const ctx = input.getContext('2d', { willReadFrequently: true });
  if (!ctx) throw new Error('영상 처리 공간이 부족해요. 다른 창을 닫고 다시 시도해 주세요.');
  const w = video.videoWidth,
    h = video.videoHeight;
  const original = { x: w / 2, y: h / 2, width: w, height: h };
  let previous;

  async function infer(t, region) {
    const scale = Math.min(width / region.width, height / region.height);
    const left = width / 2 - region.x * scale,
      top = height / 2 - region.y * scale;
    ctx.fillRect(0, 0, width, height);
    ctx.drawImage(video, left, top, w * scale, h * scale);
    const points = await inferPixels(ctx.getImageData(0, 0, width, height).data);
    const mapped = points.map(([x, y, s]) => [
      (x * width - left) / scale / w,
      (y * height - top) / scale / h,
      s,
    ]);
    return measurePose(t, mapped, w / h);
  }

  function follow(pose) {
    // 손발이 움직일 여유를 두고 직전에 찾은 사람 주변만 확대한다.
    const points = pose.points.filter(visible);
    const xs = points.map((p) => p[0] * w),
      ys = points.map((p) => p[1] * h);
    // 상체가 흐려진 동안 다리만 확대하면 다음 프레임에서 어깨를 다시 찾기 어렵다.
    if (!visible(pose.points[5]) || !visible(pose.points[6])) {
      ys.push((pose.hip - Math.max(0.25, pose.leg)) * h);
    }
    const x1 = Math.min(...xs),
      x2 = Math.max(...xs),
      y1 = Math.min(...ys),
      y2 = Math.max(...ys);
    return {
      x: (x1 + x2) / 2,
      y: (y1 + y2) / 2,
      width: (x2 - x1) * 1.55,
      height: (y2 - y1) * 1.55,
    };
  }

  return async (t, anchor) => {
    // 재탐색은 직전 영상 끝의 좌표 대신 이 장면의 1차 측정 위치에서 시작한다.
    const last = anchor ?? previous;
    let result;
    if (last?.points && Math.abs(t - last.t) < 0.31) result = await infer(t, follow(last));
    if (!result?.points) {
      result = await infer(t, original);
      if (result.points) {
        const close = await infer(t, follow(result));
        if (close.points) result = close;
      }
    }
    previous = result;
    return result;
  };
}
