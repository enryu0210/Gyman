import { jointAngle, visible } from './motion.js';

const deg = (x, y) => Math.atan2(Math.abs(x), y) * 180 / Math.PI;
const show = (value) => Math.round(value) + '°';
const good = (p) => visible(p) && p[2] >= 0.45;

// 세로와 가로 영상에서 같은 각도가 나오도록 가로축을 영상 높이 단위로 환산한다.
function read(kind, frame, aspect, i) {
  const p = frame.points;
  if (!p || ![5, 6, 11, 12].every((n) => good(p[n]))) return;
  const dx = (a, b) => (a[0] - b[0]) * aspect;
  const [s, e, w, h, k, a] = [i - 6, i - 4, i - 2, i, i + 2, i + 4].map((n) => p[n]);
  const length = Math.hypot(dx(s, h), s[1] - h[1]);
  if (length < 0.08 || Math.abs(dx(p[5], p[6])) > length * 0.5 ||
      Math.abs(dx(p[11], p[12])) > length * 0.4) return;
  const angle = (u, v, z) => jointAngle(u, v, z, aspect);
  const t = frame.t;
  if (kind === 'bench') {
    // 누운 몸통과 위로 든 팔만 본다. 손목 좌표를 바벨 중심으로 간주하지 않는다.
    if (![e, w].every(good) || Math.abs(s[1] - h[1]) > 0.55 * length || w[1] >= e[1]) return;
    const elbow = angle(s, e, w);
    if (elbow == null) return;
    return { t, bend: elbow, tilt: deg(dx(w, e), e[1] - w[1]),
      depth: 100 * (e[1] - s[1]) / length, wrist: w[1] };
  }
  if (![k, a].every(good) || h[1] <= s[1] || a[1] <= k[1]) return;
  const knee = angle(h, k, a), hip = angle(s, h, k);
  if (knee == null || hip == null) return;
  const torso = deg(dx(s, h), h[1] - s[1]);
  if (kind === 'deadlift') {
    if (!good(w) || w[1] <= s[1]) return;
    return { t, bend: hip, knee, torso, wrist: w[1], low: w[1] >= k[1] - 0.1 * length };
  }
  const j = i === 11 ? 12 : 11;
  if (![p[j + 2], p[j + 4]].every(good)) return;
  const rear = angle(p[j], p[j + 2], p[j + 4]);
  if (rear == null) return;
  // 앞 무릎이 벌어진 발 방향으로 나와야 뒷다리를 앞다리로 중복 집계하지 않는다.
  const stride = dx(a, p[j + 4]);
  const lead = Math.abs(stride) > 0.65 * length &&
    dx(k, h) * Math.sign(stride) > 0.25 * length;
  return { t, bend: knee, rear, lead, torso, depth: 100 * (h[1] - k[1]) / length };
}

const limits = {
  deadlift: { low: 115, high: 148 },
  lunge: { low: 125, high: 150 },
  bench: { low: 120, high: 145 },
};

function describe(kind, low, end) {
  const finish = show(end.bend);
  if (kind === 'bench') return {
    detail: '팔꿈치 ' + show(low.bend) + ' → ' + finish + ' · 하단 전완 기울기 ' + show(low.tilt),
    target: low.depth >= 0 ? '팔꿈치 중심이 어깨 높이 이하' : '팔꿈치 중심이 어깨보다 높음',
    draft: '내린 장면에서 팔꿈치와 손목의 정렬을 함께 확인해 보세요.',
  };
  if (kind === 'lunge') return {
    detail: '앞 무릎 ' + show(low.bend) + ' → ' + finish + ' · 뒤 무릎 ' + show(low.rear) +
      ' · 상체 기울기 ' + show(low.torso),
    target: Math.abs(low.depth) <= 10 ? '앞 허벅지가 수평 부근' :
      low.depth > 0 ? '골반이 앞 무릎보다 낮음' : '골반이 앞 무릎보다 높음',
    draft: '내려간 장면에서 앞 허벅지의 높이와 상체 기울기를 함께 확인해 보세요.',
  };
  return {
    detail: '고관절 ' + show(low.bend) + ' → ' + finish + ' · 무릎 ' + show(low.knee) +
      ' → ' + show(end.knee) + ' · 상체 ' + show(low.torso) + ' → ' + show(end.torso),
    target: end.knee >= 160 && end.torso <= 15 && end.bend >= 160
      ? '일어선 자세 기준 충족' : '마무리 무릎과 상체 각도 확인',
    draft: '들어 올린 뒤 무릎과 몸통이 어떻게 펴지는지 함께 확인해 보세요.',
  };
}

function cycles(kind, track) {
  const { low, high } = limits[kind];
  const rows = [];
  let start, peak, previous, ready = false, count = 0;
  for (const [index, f] of track.entries()) {
    // 가림 전후의 서로 다른 반복을 이어 붙이지 않는다.
    if (!f || (previous && f.t - previous.t > 0.26)) {
      start = peak = null;
      ready = false;
      if (!f) continue;
    }
    previous = f;
    if (f.bend >= high) {
      if (start && count >= 2 && f.t - start.t <= 10) {
        // 임계각을 막 지난 순간보다 실제로 가장 펴진 장면을 마무리 각도로 사용한다.
        let end = f;
        for (let j = index + 1; j < track.length; j++) {
          const next = track[j];
          if (!next || next.t - track[j - 1].t > 0.26 || next.t - f.t > 0.8 ||
              next.bend < high) break;
          if (next.bend > end.bend) end = next;
        }
        const complete = kind === 'lunge' ? peak.lead :
          peak.wrist - end.wrist > 0.04 && (kind !== 'deadlift' || peak.low);
        if (complete) rows.push({ kind, time: Math.round(peak.t * 1000),
          ...describe(kind, peak, end) });
      }
      start = peak = null;
      ready = true;
    } else if (f.bend <= low && (ready || kind === 'deadlift')) {
      if (!start) { start = peak = f; count = 0; }
      count++;
      if (f.bend < peak.bend) peak = f;
    }
  }
  return rows;
}

export function reviewLift(kind, samples, aspect) {
  if (!Object.hasOwn(limits, kind) || !Number.isFinite(aspect) || aspect <= 0) return [];
  const tracks = [11, 12].map((i) => samples.map((f) => read(kind, f, aspect, i)));
  const sets = tracks.map((track) => cycles(kind, track));
  // 교대 런지는 양쪽을 합치되 나머지 운동은 한쪽 관절만 일관되게 사용한다.
  const rows = kind === 'lunge' ? sets.flat().sort((a,b) => a.time - b.time)
    .filter((r, i, all) => !i || r.time - all[i - 1].time > 500)
    : sets[0].length >= sets[1].length ? sets[0] : sets[1];
  if (rows.length) rows[0].trend = '검토 후보 ' + rows.length +
    '개 · 측면 영상에서 보이는 관절 기준이에요. 가림이나 짧은 동작은 빠질 수 있어요.';
  return rows;
}
