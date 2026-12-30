import { motionCandidates } from './bench-motion.js';
import { jointAngle, visible } from './motion.js';

const deg = (x, y) => Math.atan2(Math.abs(x), y) * 180 / Math.PI;
const show = (value) => value == null ? '보류' : Math.round(value) + '°';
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
  if (!good(k) || h[1] <= s[1]) return;
  // 원판이 발목을 가려도 고관절은 보일 수 있다. 무릎 각도를 대체 추정하지 않는다.
  const knee = good(a) && a[1] > k[1] ? angle(h, k, a) : null;
  const hip = angle(s, h, k);
  if (hip == null) return;
  const torso = deg(dx(s, h), h[1] - s[1]);
  if (kind === 'deadlift') {
    if (!good(w) || w[1] <= s[1] || (hip >= 148 && knee == null)) return;
    return { t, bend: hip, knee, torso, wrist: w[1], low: w[1] >= k[1] - 0.1 * length,
      nearKnee: w[1] >= k[1] - 0.2 * length };
  }
  const j = i === 11 ? 12 : 11;
  if (knee == null || !good(p[j + 2])) return;
  const rear = good(p[j + 4]) ? angle(p[j], p[j + 2], p[j + 4]) : null;
  // 앞 무릎이 벌어진 발 방향으로 나와야 뒷다리를 앞다리로 중복 집계하지 않는다.
  // 뒷발이 가려지면 양 무릎이 벌어진 방향으로 앞다리만 판별한다.
  const bothFeet = good(p[j + 4]);
  const stride = bothFeet ? dx(a, p[j + 4]) : dx(k, p[j + 2]);
  const lead = Math.abs(stride) > (bothFeet ? 0.65 : 0.45) * length &&
    dx(k, h) * Math.sign(stride) > 0.25 * length;
  return { t, bend: knee, rear, lead, torso, depth: 100 * (h[1] - k[1]) / length };
}

const limits = {
  deadlift: { low: 130, high: 148 },
  lunge: { low: 125, high: 150 },
  bench: { low: 120, high: 145 },
};

function describe(kind, low, end) {
  const finish = show(end.bend);
  if (kind === 'bench') return {
    measured: Math.round(low.bend),
    detail: '팔꿈치 ' + show(low.bend) + ' → ' + finish + ' · 하단 전완 기울기 ' + show(low.tilt),
    target: low.depth >= 0 ? '팔꿈치 중심이 어깨 높이 이하' : '팔꿈치 중심이 어깨보다 높음',
    draft: '내린 장면에서 팔꿈치와 손목의 정렬을 함께 확인해 보세요.',
  };
  if (kind === 'lunge') return {
    measured: Math.round(low.bend),
    detail: '앞 무릎 ' + show(low.bend) + ' → ' + finish + ' · 뒤 무릎 ' + show(low.rear) +
      ' · 상체 기울기 ' + show(low.torso),
    target: Math.abs(low.depth) <= 10 ? '앞 허벅지가 수평 부근' :
      low.depth > 0 ? '골반이 앞 무릎보다 낮음' : '골반이 앞 무릎보다 높음',
    draft: '내려간 장면에서 앞 허벅지의 높이와 상체 기울기를 함께 확인해 보세요.',
  };
  return {
    measured: Math.round(low.bend),
    detail: '고관절 ' + show(low.bend) + ' → ' + finish + ' · 무릎 ' + show(low.knee) +
      ' → ' + show(end.knee) + ' · 상체 ' + show(low.torso) + ' → ' + show(end.torso),
    checkFinish: end.knee < 160 || end.torso > 15 || end.bend < 160,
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
      // 빠른 들기는 손목이 낮은 시점과 고관절을 펴는 중간 표본, 마무리가 연속이면 검토한다.
      const rising = start && kind === 'deadlift' && f.t - start.t >= 0.39 &&
        track[index - 1].bend > start.bend && track[index - 1].bend < f.bend;
      // 시작점이 한 장만 보인 빠른 들기는 연속 두 장에서 일어선 상태를 확인한다.
      // 시작 자세는 확정하지 않고 검토할 시각만 남긴다.
      const nextFrame = track[index + 1];
      const rapid = kind === 'deadlift' && count === 1 && !rising && peak?.nearKnee &&
        nextFrame && nextFrame.t - f.t <= 0.26 && nextFrame.bend >= high &&
        f.bend - peak.bend >= 30 && peak.wrist - f.wrist > 0.1 &&
        peak.wrist - nextFrame.wrist > 0.1;
      if (start && (count >= 2 || rising || rapid) && f.t - start.t <= 10) {
        // 임계각을 막 지난 순간보다 실제로 가장 펴진 장면을 마무리 각도로 사용한다.
        let end = f;
        for (let j = index + 1; j < track.length; j++) {
          const next = track[j];
          if (!next || next.t - track[j - 1].t > 0.26 || next.t - f.t > 0.8 ||
              next.bend < high) break;
          if (next.bend > end.bend) end = next;
        }
        const complete = kind === 'lunge' ? peak.lead :
          peak.wrist - end.wrist > 0.04 && (kind !== 'deadlift' || peak.low || rapid);
        if (complete) {
          const result = describe(kind, peak, end);
          if (rapid) {
            result.detail = '손목과 고관절이 빠르게 올라오는 구간이에요.';
            result.target = '시작 자세 판단 보류';
            result.guidance = '시작점이 한 장만 보여요. 원본에서 확인해 주세요.';
            result.measured = null;
            result.draft = null;
          }
          if (!ready && kind === 'lunge') {
            // 하강이 가려진 경우 복귀 구간만 남기고 완전한 최저점과 섞지 않는다.
            result.detail = '하강 보류 · 복귀 구간만 확인 · ' + result.detail;
            result.target = '최저점 판단 보류';
            result.guidance = '내려가는 장면을 원본에서 확인해 주세요.';
            result.measured = null;
            result.draft = null;
          }
          rows.push({ kind, startTime: start.t, endTime: f.t, time: Math.round(peak.t * 1000), ...result });
        }
      }
      start = peak = null;
      ready = true;
    } else if (f.bend <= low && (ready || kind !== 'bench')) {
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
  // 양쪽이 같은 반복을 봤으면 한 번만 남긴다. 한쪽이 가려진 별도 반복은 버리지 않는다.
  const primary = sets[0].length >= sets[1].length ? 0 : 1;
  const rows = [...sets[primary]];
  for (const candidate of sets[1-primary]) {
    const index = rows.findIndex(row =>
      Math.abs(candidate.time - row.time) <= 500 ||
      (candidate.startTime < row.endTime && row.startTime < candidate.endTime));
    if (index < 0) rows.push(candidate);
    else if (rows[index].guidance && !candidate.guidance) rows[index] = candidate;
  }
  rows.sort((a,b) => a.time - b.time);
  if (!rows.length && kind === 'bench') return motionCandidates(samples);
  if (rows.length) rows[0].trend = '검토 후보 ' + rows.length +
    '개 · 측면 영상에서 보이는 관절 기준이에요. 가림이나 짧은 동작은 빠질 수 있어요.';
  return rows;
}
