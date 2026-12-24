// 좌표는 원본 영상 너비와 높이에 대한 비율이다. 세로 영상의 무릎 각도는 픽셀 비율을 복원해야 한다.
export function visible(point) {
  return (
    !!point &&
    Number.isFinite(point[2]) &&
    point[2] >= 0.4 &&
    point[0] >= 0 &&
    point[0] <= 1 &&
    point[1] >= 0 &&
    point[1] <= 1
  );
}
// 영상 평면에 투영된 세 점의 내각이다. 고관절과 무릎에 같은 좌표 기준을 쓴다.
export function jointAngle(start, pivot, end, aspect) {
  if (![start, pivot, end].every(visible) || !Number.isFinite(aspect) || aspect <= 0) return null;
  const ax = (start[0] - pivot[0]) * aspect,
    ay = start[1] - pivot[1];
  const bx = (end[0] - pivot[0]) * aspect,
    by = end[1] - pivot[1];
  if (Math.min(Math.hypot(ax, ay), Math.hypot(bx, by)) < 0.025) return null;
  return (Math.atan2(Math.abs(ax * by - ay * bx), ax * bx + ay * by) * 180) / Math.PI;
}

const mean = (values) => values.reduce((a, b) => a + b, 0) / values.length;

export function measurePose(t, points, aspect) {
  const empty = { t, points: null, hip: null };
  // 어깨가 잠깐 가려져도 골반과 다리가 보이면 하체 추적은 계속한다.
  // 상체 각도와 정면 비교에는 각각 별도의 가시성 조건을 적용한다.
  if (!points || ![11, 12].every((i) => visible(points[i]))) return empty;
  const hip = (points[11][1] + points[12][1]) / 2;
  if (visible(points[5]) && visible(points[6]) && hip - (points[5][1] + points[6][1]) / 2 < 0.04)
    return empty;
  const angles = [],
    lengths = [];
  for (const side of [11, 12]) {
    const leg = [points[side], points[side + 2], points[side + 4]];
    if (!leg.every(visible)) continue;
    const angle = jointAngle(...leg, aspect);
    if (angle == null || leg[2][1] - hip < 0.05) continue;
    angles.push(angle);
    lengths.push(leg[2][1] - hip);
  }
  if (!angles.length) return empty;
  return { t, points, hip, bend: mean(angles), leg: mean(lengths) };
}

// 한 번 튄 좌표가 최저점으로 선택되지 않게 양옆 실제 관측의 높이를 함께 본다.
export function lowestSample(frames) {
  let best = null;
  let bestScore = -Infinity;
  for (let i = 1; i < frames.length - 1; i++) {
    const [before, current, after] = frames.slice(i - 1, i + 2);
    if ([before, current, after].some((frame) => frame.hip == null)) continue;
    const score = (before.hip + 2 * current.hip + after.hip) / 4;
    if (score > bestScore) {
      best = current;
      bestScore = score;
    }
  }
  return best;
}

export function findBottoms(frames) {
  const results = [];
  let standing = null;
  let descent = [];
  let lastTime = -Infinity;
  for (const frame of frames) {
    // 가림 전후를 서로 다른 동작으로 취급한다. 반복 사이에는 서 있는 구간이 필요하다.
    if (frame.hip == null || frame.t - lastTime > 0.25) {
      standing = null;
      descent = [];
    }
    lastTime = frame.t;
    if (frame.hip == null) continue;
    if (!standing) {
      if (frame.bend >= 150) standing = frame;
      continue;
    }
    // 정면에서는 앉아도 화면에 투영된 무릎이 거의 펴져 보인다.
    // 발목과 골반의 높이 차이가 줄기 시작하면 서기 기준을 고정한다.
    const drop = 1 - frame.leg / standing.leg;
    if (!descent.length && frame.bend > 135 && drop < 0.09) {
      if (frame.bend >= 150 && drop <= 0) standing = frame;
      continue;
    }
    descent.push(frame);

    // 영상이 도중에 끊겼을 때도 일어나기 시작한 것이 보이는 장면만 남긴다.
    if ((frame.bend < 150 || drop > 0.09) && frame !== frames.at(-1)) continue;
    const candidate = lowestSample([standing, ...descent]);
    if (
      candidate &&
      candidate.hip - standing.hip > standing.leg * 0.09 &&
      candidate.hip - frame.hip > standing.leg * 0.045 &&
      ((candidate.bend <= 135 && frame.bend - candidate.bend > 9) ||
        (candidate.leg < standing.leg * 0.8 &&
          frame.leg - candidate.leg > standing.leg * 0.08 &&
          descent.filter((sample) => sample.leg < standing.leg * 0.84).length >= 2)) &&
      descent.length >= 3
    ) {
      results.push(candidate);
    }
    standing = frame.bend >= 150 ? frame : null;
    descent = [];
  }
  return results;
}

// 긴 영상을 휴대폰에서 재생할 때 매번 첫 프레임부터 찾지 않는다.
export function sampleIndex(frames, t) {
  let low = 0,
    high = frames.length;
  while (low < high) {
    const mid = Math.floor((low + high) / 2);
    if (frames[mid].t < t) low = mid + 1;
    else high = mid;
  }
  return low;
}

// 동영상 재생 시 둘 다 관측된 관절만 보간한다. 가려진 구간에 뼈대를 만들어 넣지 않는다.
export function poseAt(frames, t) {
  if (!frames.length) return null;
  const index = sampleIndex(frames, t);
  if (index === frames.length || index === 0) {
    const edge = frames[index === 0 ? 0 : frames.length - 1];
    return Math.abs(t - edge.t) <= 0.21 ? edge.points : null;
  }
  const a = frames[index - 1],
    b = frames[index];
  if (Math.abs(t - b.t) < 0.001) return b.points;
  if (!a.points || !b.points || b.t - a.t > 0.25) return null;
  const f = (t - a.t) / (b.t - a.t);
  return a.points.map((p, i) => {
    const q = b.points[i];
    if (!visible(p) || !visible(q)) return null;
    return [p[0] + (q[0] - p[0]) * f, p[1] + (q[1] - p[1]) * f, Math.min(p[2], q[2])];
  });
}
