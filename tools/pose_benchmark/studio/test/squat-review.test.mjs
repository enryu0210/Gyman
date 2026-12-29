import { test } from 'node:test';
import assert from 'node:assert/strict';
import { trace } from './trace.mjs';
import { advice } from '../intervals.js';
import { reviewSquats } from '../squat-review.js';

function review({ decisions, intervals, samples }) {
  return reviewSquats(decisions, intervals, samples, advice);
}

test('무릎과 골반이 다른 구간에서 최대일 때 문구와 단위를 구분한다', () => {
  const rows = review(trace({ move: (t, active) => active ? {
    inward: t === 0.6 ? 0.04 : t <= 1 ? 0.03 : 0,
    tilt: t === 1 ? 0.024 : t >= 0.6 ? 0.015 : 0,
  } : {} }));
  assert.deepEqual(rows.map((r) => r.kind), ['knees', 'bottom', 'balance']);
  assert.match(rows[0].draft, /내려갈 때 무릎/);
  assert.match(rows[0].detail, /%/);
  assert.match(rows[2].draft, /올라올 때 양쪽 골반/);
  assert.match(rows[2].detail, /°/);
});

test('최저점과 변화가 겹치면 같은 사진을 중복하지 않는다', () => {
  const rows = review(trace({ move: (t, active) =>
    active ? { inward: t === 0.8 ? 0.04 : 0.03 } : {} }));
  assert.equal(rows.length, 1);
  assert.match(rows[0].draft, /가장 낮은 지점에서 무릎/);
});

test('가린 장면에는 회원 초안을 넣지 않고 후반 비교도 보류한다', () => {
  const [row] = review(trace({ move: () => ({ hide: 13 }) }));
  assert.ok(row.guidance);
  assert.equal(row.draft, null);
  assert.match(row.trend, /보류/);
});

test('한 반복의 여러 관측을 한 번으로 세고 후반의 변화만 따로 표시한다', () => {
  const set = { decisions: [], intervals: [], samples: [] };
  for (let i = 0; i < 4; i++) {
    const rep = trace({ move: (_, active) => active && i >= 2 ? { inward: 0.04 } : {} });
    const shift = i * 2;
    const span = (r) => ({ ...r, start: r.start + shift, end: r.end + shift });
    set.samples.push(...rep.samples.map((s) => ({ ...s, t: s.t + shift })));
    set.decisions.push(...rep.decisions.map((r) =>
      ({ ...r, t: r.t + shift, windows: r.windows.map(span) })));
    set.intervals.push(...rep.intervals.map((r) => ({ ...span(r), peak: r.peak + shift })));
  }
  assert.match(review(set)[0].trend, /무릎 모임 0→2회/);
  set.samples = set.samples.filter((s) => s.t <= 6.8);
  assert.match(review(set)[0].trend, /비교 보류/);
  assert.match(review(set).at(-1).detail, /상승 보류/);
});
