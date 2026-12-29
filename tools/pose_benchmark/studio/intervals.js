import { measureForm } from './measurements.js';
import { visible } from './motion.js';

// 이 수치는 영상을 다시 볼 지점을 줄이기 위한 초기값이다. 운동 수행의 등급을 매기지 않는다.
const minSeconds = 0.3;
const joints = [5, 6, 11, 12, 13, 14, 15, 16];
export const advice = {
  standing: '두 다리를 펴고 잠시 서 있는 모습부터 촬영해 주세요.',
  hidden: '어깨부터 양쪽 발목까지 가리지 않게 찍어 주세요.',
  weak: '관절 위치가 불확실해요. 무릎과 발목이 배경과 구분되도록 밝은 곳에서 촬영해 주세요.',
  turned: '몸통이 돌아가거나 한쪽이 짧게 보여요. 양쪽 어깨와 골반이 카메라를 향하게 해 주세요.',
  view: '측면·사선이거나 좌우가 겹쳐 보여요. 정면에 카메라를 놓아 주세요.',
  feet: '양발을 고정하고 카메라를 수평으로 맞춰 주세요.',
  unstable: '서 있는 동안 자세와 카메라를 잠시 고정해 주세요.',
  short: '비교할 장면이 짧거나 끊겨요. 한 동작 전체가 보이게 찍어 주세요.',
};

function observe(frame, base, aspect) {
  const p = frame?.points;
  if (!p || !joints.every((i) => visible(p[i]))) return { issue: 'hidden' };
  // 어깨는 구도 확인에만 사용한다. 수치를 계산하는 하체와 달리 한쪽만 경계값인 경우를 허용한다.
  if (joints.slice(2).some((i) => p[i][2] < 0.45) || Math.max(p[5][2], p[6][2]) < 0.45)
    return { issue: 'weak' };
  // 좌우가 겹치거나 뒤바뀐 경우, 발을 옮긴 경우와 좁은 사선 촬영을 보수적으로 제외한다.
  const direction = Math.sign(base.ankleSpan);
  const span = (i) => ((p[i][0] - p[i + 1][0]) * aspect * direction) / base.length;
  if (span(5) < 0.32 || span(11) < 0.2 || span(15) < 0.28) return { issue: 'view' };
  // 사선 회전으로 한쪽 몸통이 짧아지거나 어깨와 골반 폭이 함께 줄면 정면 수치로 해석하지 않는다.
  const a = p[11][1] - p[5][1], b = p[12][1] - p[6][1];
  if (Math.min(a, b) < 0.55 * Math.max(a, b) || Math.min(a, b) <= 0 ||
      (span(5) < base.shoulderWidth * 0.76 && span(11) < base.hipWidth * 0.76))
    return { issue: 'turned' };
  if (
    Math.abs(p[15][1] - p[16][1]) > base.length * 0.08 ||
    Math.abs(span(15) - Math.abs(base.ankleSpan) / base.length) > 0.08
  )
    return { issue: 'feet' };
  const form = measureForm(p, aspect, base);
  if (form.spacing == null || form.pelvis == null) return { issue: 'view' };
  // 무릎 폭을 같은 순간의 발목 간격에 맞춰 줌이나 양발의 작은 이동을 상쇄한다.
  const scale = Math.abs(base.ankleSpan) / (span(15) * base.length);
  form.narrowing = 100 - (100 + form.spacing) * scale;
  form.footTilt = Math.atan2((p[16][1] - p[15][1]) * direction, span(15) * base.length) * 180 / Math.PI;
  return { form };
}

// 각 표본의 시간 간격은 0.05초 또는 0.2초다. 정밀 분석으로 표본만 늘어난 순간을
// 오래 지속된 변화로 오인하지 않도록 연속된 관측의 양 끝 시각으로 판단한다.
function collect(rows, mode, score) {
  const runs = [];
  let run;
  for (const { t, form } of rows) {
    const value = form ? score(form) : 0;
    if (!value || !run || t - run.end > 0.25 || run.value * value < 0) {
      run = null;
      if (!value) continue;
      run = { mode, start: t, end: t, peak: t, value };
      runs.push(run);
    }
    run.end = t;
    if (Math.abs(value) > Math.abs(run.value)) {
      run.value = value;
      run.peak = t;
    }
  }
  return runs.filter((run) => run.end - run.start >= minSeconds - 1e-6);
}

export function findIntervals(samples, references, scenes, aspect) {
  const intervals = [];
  const decisions = [];
  const index = new Map(samples.map((sample, i) => [sample.t, i]));
  for (const { t } of scenes) {
    const middle = index.get(t);
    const base = references[middle];
    const decision = { t, issue: 'standing', windows: [] };
    decisions.push(decision);
    if (!base) continue;
    const first = observe(samples[index.get(base.t)], base, aspect);
    const previous = observe(samples[index.get(base.previousTime)], base, aspect);
    const initial = first.form,
      prior = previous.form;
    decision.issue = first.issue || previous.issue || 'unstable';
    if (
      !initial ||
      !prior ||
      Math.abs(prior.spacing) > 12 ||
      Math.abs(initial.pelvis - prior.pelvis) > 4 ||
      Math.abs(initial.footTilt - prior.footTilt) > 4
    )
      continue;

    // 한 동작의 서기 기준이 바뀌거나 사라지면 다음 동작으로 이어 붙이지 않는다.
    const rows = [];
    for (let i = index.get(base.t); i < samples.length && references[i] === base; i++) {
      const frame = samples[i];
      const reading = frame.leg <= base.length * 0.88 ? observe(frame, base, aspect) : {};
      rows.push({ t: frame.t, ...reading });
    }
    // 최저점 자체가 가려졌을 때 앞뒤의 정상 장면으로 대신 판정하지 않는다.
    const bottom = rows.find((row) => row.t === t);
    if (bottom?.issue) {
      decision.issue = bottom.issue;
      continue;
    }
    const coverage = collect(rows, 'coverage', () => 1);
    if (!coverage.some(({ start, end }) => start <= t + 0.1 && end >= t - 0.1)) {
      // 한 장의 문제를 전체 영상의 사유로 단정하지 않고 최저점과 가장 가까운 관측을 고른다.
      const blocked = rows
        .filter((r) => r.issue)
        .sort((a, b) => Math.abs(a.t - t) - Math.abs(b.t - t));
      decision.issue = blocked[0]?.issue ?? 'short';
      continue;
    }
    decision.issue = null;
    decision.windows = coverage.map(({ start, end }) => ({ start, end }));
    const direction = Math.sign(base.ankleSpan);
    const knees = collect(rows, 'knees', (form) => {
      // 발목에 비해 실제로 안쪽으로 움직인 무릎이 있어야 단순한 화면 축소와 구별된다.
      const inward = Math.max(-direction * form.left.travel, direction * form.right.travel);
      return form.narrowing >= 20 - 1e-6 && form.spacing <= -12 && inward >= 4 ? form.narrowing : 0;
    });
    const balance = collect(rows, 'balance', (form) => {
      // 발목선까지 함께 돌아간 경우 카메라 기울기를 골반 변화로 세지 않는다.
      const roll = form.footTilt - (initial.footTilt + prior.footTilt) / 2;
      const raw = form.pelvis - (initial.pelvis + prior.pelvis) / 2;
      const change = raw - roll;
      // 발목선만 변한 경우에는 골반 이상 신호를 새로 만들지 않는다.
      if (Math.abs(raw) < 5 || raw * change <= 0) return 0;
      // 항상 기울어진 카메라나 원래 기울어져 있던 골반이 수평으로 돌아오는 경우를 거른다.
      return Math.abs(change) >= 7 && Math.abs(form.pelvis - roll) >= 6 && change * (form.pelvis - roll) > 0
        ? change
        : 0;
    });
    intervals.push(...knees, ...balance);
  }
  return {
    reviewed: decisions.filter((d) => !d.issue).length,
    decisions,
    intervals: intervals.sort((a, b) => a.start - b.start),
  };
}
