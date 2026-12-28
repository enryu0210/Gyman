import { visible } from './motion.js';

const torso = [5, 6, 11, 12];
const legs = [13, 14, 15, 16];
const body = [...torso, ...legs];
const head = [0, 1, 2, 3, 4];
const arms = [7, 8, 9, 10];
const holdMs = 2000;
const maxGap = 500;

// COCO 17점에는 정수리와 발끝이 없다. 얼굴·귀와 발목 바깥에 여백을 요구한다.
export function framing(points, aspect, view) {
  if (!points || points.length !== 17 || !(aspect > 0) || !Number.isFinite(aspect)) return 'body';
  const seen = (i) => visible(points[i]);
  const y = (i) => points[i][1];
  const x = (i) => points[i][0];
  const face = head.filter(seen);
  if (face.length < 2 || !body.every(seen)) return 'body';
  if (body.some((i) => points[i][2] < (view === 'side' ? 0.42 : 0.46))) return 'body';
  if (view === 'side' ? !(seen(9) || seen(10)) : !seen(9) || !seen(10)) return 'body';
  if (
    Math.min(...face.map(y)) < 0.115 ||
    Math.max(y(15), y(16)) > 0.92 ||
    points.some((p) => visible(p) && (p[0] < 0.045 || p[0] > 0.955))
  )
    return 'margin';
  if (Math.abs((x(11) + x(12)) / 2 - 0.5) > 0.15) return 'center';
  for (const i of [5, 6]) {
    if (
      y(i) - Math.min(...face.map(y)) < 0.035 ||
      y(i + 6) - y(i) < 0.125 ||
      y(i + 8) - y(i + 6) < 0.08 ||
      y(i + 10) - y(i + 8) < 0.08
    )
      return 'stand';
    if (y(i + 10) - y(i) < 0.43) return 'closer';
  }
  // 방향은 좌우 관절 간격으로 추정하며 촬영 뒤 사람이 최종 확인한다.
  const shoulders = (x(5) - x(6)) * aspect;
  const hips = (x(11) - x(12)) * aspect;
  if (view === 'side') {
    if (Math.abs(shoulders) > 0.07 || Math.abs(hips) > 0.05) return 'direction';
  } else {
    const sign = view === 'front' ? 1 : -1;
    if (sign * shoulders < 0.085 || sign * hips < 0.045) return 'direction';
  }
  return 'ready';
}

function moved(first, now, aspect) {
  const distance = (i) => Math.hypot((first[i][0] - now[i][0]) * aspect, first[i][1] - now[i][1]);
  // 몸통 전체 이동은 개별 관절의 추정 오차보다 작은 변화도 잡는다.
  const mean = torso.reduce((sum, i) => sum + distance(i), 0) / torso.length;
  if (mean > 0.016 || body.some((i) => distance(i) > 0.032)) return true;
  const shared = head.filter((i) => visible(first[i]) && visible(now[i]));
  if (!shared.length || shared.some((i) => distance(i) > 0.035)) return true;
  return arms.some((i) => visible(first[i]) && visible(now[i]) && distance(i) > 0.04);
}

export function createStability(view) {
  let anchor,
    previous,
    started,
    last,
    count = 0;
  let done = false;
  function reset(stage) {
    count = 0;
    anchor = previous = null;
    return { stage, elapsed: 0, capture: false };
  }
  return {
    reset,
    sample(points, aspect, time, multiple = false, adjustment = null) {
      if (done) return { stage: 'review', elapsed: holdMs, capture: false };
      if (multiple) return reset('multiple');
      const frame = framing(points, aspect, view);
      if (frame !== 'ready') return reset(frame);
      if (adjustment) return reset(adjustment);
      if (!Number.isFinite(time)) return reset('body');
      // 처리 지연과 반복 프레임을 정지 시간으로 인정하지 않는다.
      if (count && (time <= last || time - last > maxGap)) reset('body');
      if (count && (moved(previous, points, aspect) || moved(anchor, points, aspect))) {
        return reset('moving');
      }
      if (!count) {
        anchor = points;
        started = time;
      }
      count++;
      previous = points;
      last = time;
      done = count >= 8 && time - started >= holdMs;
      return {
        stage: 'steady',
        elapsed: done ? holdMs : Math.min(1900, Math.floor((time - started) / 100) * 100),
        capture: done,
      };
    },
  };
}
