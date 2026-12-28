import { framing } from './live-stability.js';
import { createTracker } from './tracking.js';

// 기울기나 체형을 따라 하도록 유도하지 않고 화면 안에서의 크기와 중심만 비교한다.
export function anchors(points) {
  const middle = (index, axis) => (points[index][axis] + points[index + 1][axis]) / 2;
  return { x: middle(11, 0), top: middle(5, 1), bottom: middle(15, 1) };
}

export function alignment(target, points) {
  if (!target) return null;
  const current = anchors(points);
  const difference = current.bottom - current.top - (target.bottom - target.top);
  if (difference < -0.045) return 'nearer';
  if (difference > 0.045) return 'farther';
  const dy = (current.top + current.bottom - target.top - target.bottom) / 2;
  if (Math.abs(dy) > 0.035) return dy > 0 ? 'up' : 'down';
  const dx = current.x - target.x;
  if (Math.abs(dx) > 0.05) return dx > 0 ? 'left' : 'right';
  return null;
}

export async function referenceFor(bytes, view, call, signal) {
  if (!bytes) return null;
  const image = await createImageBitmap(new Blob([bytes], { type: 'image/jpeg' }));
  try {
    signal.throwIfAborted();
    const tracker = createTracker(image, call);
    const points = await tracker.fullFrame();
    if (framing(points, image.width / image.height, view) !== 'ready' || await tracker.hasPair()) {
      throw Error('기준 구도 확인 필요');
    }
    return anchors(points);
  } finally {
    image.close();
  }
}

export function drawReference(ctx, target, width, height, unit) {
  if (!target) return;
  ctx.save();
  ctx.strokeStyle = '#77e3ff';
  ctx.shadowColor = '#101316';
  ctx.shadowBlur = 4 * unit;
  ctx.lineWidth = 2 * unit;
  ctx.setLineDash([7 * unit, 5 * unit]);
  ctx.beginPath();
  const x = target.x * width;
  for (const y of [target.top, target.bottom]) {
    ctx.moveTo(x - width * 0.25, y * height);
    ctx.lineTo(x + width * 0.25, y * height);
  }
  ctx.moveTo(x, target.top * height);
  ctx.lineTo(x, target.bottom * height);
  ctx.stroke();
  ctx.restore();
}
