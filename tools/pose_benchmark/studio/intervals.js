import { measureForm } from './measurements.js';
import { visible } from './motion.js';

// 이 수치는 영상을 다시 볼 지점을 줄이기 위한 초기값이다. 운동 수행의 등급을 매기지 않는다.
const minSeconds = 0.3;
const joints = [5, 6, 11, 12, 13, 14, 15, 16];

function observe(frame, base, aspect) {
  const p = frame?.points;
  if (!p || !joints.every((i) => visible(p[i]))) return null;
  // 좌우가 겹치거나 뒤바뀐 경우, 발을 옮긴 경우와 좁은 사선 촬영을 보수적으로 제외한다.
  const direction = Math.sign(base.ankleSpan);
  const span = (i) => ((p[i][0] - p[i + 1][0]) * aspect * direction) / base.length;
  if (
    span(5) < 0.32 ||
    span(11) < 0.2 ||
    span(15) < 0.28 ||
    Math.abs(p[15][1] - p[16][1]) > base.length * 0.08 ||
    Math.abs(span(15) - Math.abs(base.ankleSpan) / base.length) > 0.08
  )
    return null;
  const form = measureForm(p, aspect, base);
  if (form.spacing == null || form.pelvis == null) return null;
  return form;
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
  let reviewed = 0;
  const index = new Map(samples.map((sample, i) => [sample.t, i]));
  for (const { t } of scenes) {
    const middle = index.get(t);
    const base = references[middle];
    if (!base) continue;
    const initial = observe(samples[index.get(base.t)], base, aspect);
    const prior = observe(samples[index.get(base.previousTime)], base, aspect);
    if (
      !initial ||
      !prior ||
      Math.abs(prior.spacing) > 12 ||
      Math.abs(initial.pelvis - prior.pelvis) > 4
    )
      continue;

    // 한 동작의 서기 기준이 바뀌거나 사라지면 다음 동작으로 이어 붙이지 않는다.
    const rows = [];
    for (let i = index.get(base.t); i < samples.length && references[i] === base; i++) {
      const frame = samples[i];
      const form = frame.leg <= base.length * 0.88 ? observe(frame, base, aspect) : null;
      rows.push({ t: frame.t, form });
    }
    const coverage = collect(rows, 'coverage', () => 1);
    if (!coverage.some(({ start, end }) => start <= t + 0.1 && end >= t - 0.1)) continue;
    reviewed++;
    const direction = Math.sign(base.ankleSpan);
    const knees = collect(rows, 'knees', (form) => {
      // 발목에 비해 실제로 안쪽으로 움직인 무릎이 있어야 단순한 화면 축소와 구별된다.
      const inward = Math.max(-direction * form.left.travel, direction * form.right.travel);
      return form.spacing <= -20 && inward >= 4 ? -form.spacing : 0;
    });
    const balance = collect(rows, 'balance', (form) => {
      const change = form.pelvis - initial.pelvis;
      // 항상 기울어진 카메라나 원래 기울어져 있던 골반이 수평으로 돌아오는 경우를 거른다.
      return Math.abs(change) >= 7 && Math.abs(form.pelvis) >= 6 && change * form.pelvis > 0
        ? change
        : 0;
    });
    intervals.push(...knees, ...balance);
  }
  return { reviewed, intervals: intervals.sort((a, b) => a.start - b.start) };
}
