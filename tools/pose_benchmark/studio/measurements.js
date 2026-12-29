import { jointAngle, sampleIndex, visible } from './motion.js';

const deg = (y, x) => (Math.atan2(y, x) * 180) / Math.PI;
const middle = (a, b) => [(a[0] + b[0]) / 2, (a[1] + b[1]) / 2];

function leg(points, hipIndex, aspect) {
  const shoulder = points[hipIndex - 6],
    hip = points[hipIndex];
  const knee = points[hipIndex + 2],
    ankle = points[hipIndex + 4];
  const angle = jointAngle(hip, knee, ankle, aspect);
  return {
    knee: angle,
    hip: jointAngle(shoulder, hip, knee, aspect),
    // 발목을 원점으로 잡아 화면 전체가 옆으로 이동한 양을 무릎의 이동으로 세지 않는다.
    offset: angle === null ? null : knee[0] - ankle[0],
  };
}

function standingFrame(frame, aspect) {
  const p = frame.points;
  if (!p || frame.bend < 160 || !visible(p[5]) || !visible(p[6])) return null;
  const left = leg(p, 11, aspect),
    right = leg(p, 12, aspect);
  // 한쪽 무릎만 펴진 자세로는 두 다리를 비교할 수 없다.
  if (!(left.knee >= 160 && right.knee >= 160)) return null;
  const length = (p[15][1] + p[16][1] - p[11][1] - p[12][1]) / 2;
  if (length < 0.1) return null;
  const shoulder = middle(p[5], p[6]),
    hip = middle(p[11], p[12]);
  const torso = deg((shoulder[0] - hip[0]) * aspect, hip[1] - shoulder[1]);
  return {
    t: frame.t,
    length,
    torso,
    left: left.offset,
    right: right.offset,
    width: (p[13][0] - p[14][0]) * aspect,
    shoulderWidth: Math.abs(p[5][0] - p[6][0]) * aspect / length,
    hipWidth: Math.abs(p[11][0] - p[12][0]) * aspect / length,
    pelvis: slope(p[11], p[12], aspect, 0.04),
    ankleSpan: (p[15][0] - p[16][0]) * aspect,
  };
}

// 두 번 연속 양쪽 다리가 펴진 구간에서만 비교 기준을 새로 정한다.
// 짧은 가림 뒤에도 다른 동작의 서기 자세를 이어 붙이지 않는다.
export function standingSeries(samples, aspect) {
  let previous = null,
    reference = null,
    tallest = 0;
  let bent = false;
  return samples.map((frame, i) => {
    // 동작 경계는 최저점을 찾을 때와 맞춘다. 두 번 연달아 충분히 펴지 못했다면
    // 두 번째 동작에 첫 번째 서기 기준이 남지 않아야 한다.
    const recovered = frame.bend >= 150 && frame.leg >= tallest * 0.91;
    if (!frame.points || (i && frame.t - samples[i - 1].t > 0.25) || (bent && recovered)) {
      reference = previous = null;
      tallest = 0;
      bent = false;
    }
    // 정면 하강 중에는 각도가 여전히 160도를 넘을 수 있어 기준이 최저점까지 따라가지 않게 한다.
    if (frame.points && (frame.bend <= 135 || frame.leg < tallest * 0.9)) bent = true;
    const current = bent || frame.leg < tallest * 0.96 ? null : standingFrame(frame, aspect);
    if (current && previous && frame.t - previous.t >= 0.15) {
      // 하강 직전 한 표본이 튀면 같은 동작에서 이미 확인한 안정적인 서기 쌍을 유지한다.
      const consistent = current.width * previous.width > 0 &&
        Math.abs(previous.width / current.width - 1) <= 0.12 &&
        current.pelvis !== null && previous.pelvis !== null &&
        Math.abs(current.pelvis - previous.pelvis) <= 4;
      if (consistent || !reference?.consistent) {
        reference = { ...current, previousTime: previous.t, consistent };
      }
      tallest = Math.max(tallest, current.length, previous.length);
    }
    previous = current;
    return reference;
  });
}

export function standingAt(samples, references, time) {
  const i = sampleIndex(samples, time);
  if (i < samples.length && Math.abs(samples[i].t - time) < 0.001) return references[i];
  return references[i - 1] ?? null;
}

// 2차원 화면에서 수평과 이루는 각도. 오른쪽 점이 높으면 양수다.
// 측면에서 좌우가 겹칠 때는 몇 픽셀의 차이도 큰 각도가 되므로 표시하지 않는다.
function slope(a, b, aspect, minWidth) {
  if (!visible(a) || !visible(b)) return null;
  const [left, right] = a[0] < b[0] ? [a, b] : [b, a];
  const width = (right[0] - left[0]) * aspect;
  return width < minWidth ? null : deg(left[1] - right[1], width);
}

function kneeMotion(p, current, base, aspect) {
  if (!base) return;
  for (const side of ['left', 'right']) {
    if (current[side].offset === null) continue;
    const displacement = current[side].offset - base[side];
    current[side].travel = (displacement * aspect * 100) / base.length;
    current[side].startX = p[side === 'left' ? 13 : 14][0] - displacement;
  }
  if (current.left.travel === null || current.right.travel === null) return;
  // 불확실한 폭을 분모에 쓰거나 좌우가 뒤바뀐 구간을 무릎 모임으로 해석하지 않는다.
  const span = (p[13][0] - p[14][0]) * aspect;
  const feet = (p[15][0] - p[16][0]) * aspect;
  const limit = 0.12 * base.length;
  if (
    Math.min(Math.abs(span), Math.abs(base.width), Math.abs(base.ankleSpan), Math.abs(feet)) <
      limit ||
    base.width * span <= 0 ||
    base.ankleSpan * feet <= 0 ||
    Math.abs(feet - base.ankleSpan) > 0.1 * base.length
  )
    return;
  current.spacing = (span / base.width - 1) * 100;
}

export function measureForm(points, aspect, reference) {
  if (!points || !Number.isFinite(aspect) || aspect <= 0) return null;
  const left = leg(points, 11, aspect),
    right = leg(points, 12, aspect);
  const form = {
    left: { ...left, travel: null },
    right: { ...right, travel: null },
    spacing: null,
    torso: null,
    shoulders: null,
    pelvis: null,
    center: null,
    reference,
  };
  if ([5, 6, 11, 12].every((i) => visible(points[i]))) {
    const shoulder = middle(points[5], points[6]),
      hip = middle(points[11], points[12]);
    const dy = hip[1] - shoulder[1];
    if (dy >= 0.065) {
      form.center = { shoulder, hip };
      form.torso = deg((shoulder[0] - hip[0]) * aspect, dy);
      const minWidth = Math.max(0.04, dy * 0.3);
      form.shoulders = slope(points[5], points[6], aspect, minWidth);
      form.pelvis = slope(points[11], points[12], aspect, minWidth);
    }
  }
  kneeMotion(points, form, reference, aspect);
  return form;
}
