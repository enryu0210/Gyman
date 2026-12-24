import { test } from 'node:test';
import assert from 'node:assert/strict';
import { findBottoms } from '../motion.js';
import { standingSeries } from '../measurements.js';
import { findIntervals } from '../intervals.js';
import { trace } from './trace.mjs';
test('정면에서 각도가 150°를 넘어도 골반이 내려갔다 올라온 장면과 원래 서기를 찾는다', () => {
  const { samples, scenes, references, intervals, reviewed } = trace();
  assert.ok(samples.every((s) => s.bend > 150));
  assert.deepEqual(
    scenes.map((f) => f.t),
    [0.8],
  );
  assert.equal(references[4].t, 0.2);
  assert.equal(reviewed, 1);
  assert.deepEqual(intervals, []);
  assert.deepEqual(findBottoms(samples.slice(0, 5)), []);
  assert.deepEqual(findBottoms(samples.map((f) => ({ ...f, leg: 0.42 }))), []);
});

test('두 변화가 겹쳐도 실제 시작·최대·종료 시각을 구별하며 반전하면 높은 방향만 바뀐다', () => {
  for (const aspect of [9 / 16, 16 / 9])
    for (const mirror of [-1, 1]) {
      const { intervals } = trace({
        aspect,
        mirror,
        move: (t, active) =>
          active
            ? {
                inward: t === 0.6 ? 0.04 : t <= 1 ? 0.03 : 0,
                tilt: t === 1 ? 0.024 : t >= 0.6 ? 0.015 : 0,
              }
            : {},
      });
      assert.deepEqual(
        intervals.map((r) => [r.mode, r.start, r.peak, r.end]),
        [
          ['knees', 0.4, 0.6, 1],
          ['balance', 0.6, 1, 1.2],
        ],
      );
      assert.equal(Math.round(intervals[0].value), 40);
      assert.equal(Math.sign(intervals[1].value), mirror);
    }
});

test('짧은 튐, 정밀 관측에서만 보인 변화와 기울기 방향이 계속 바뀌는 경우를 제외한다', () => {
  for (const times of [
    [0.4, 0.6, 0.8, 1, 1.2],
    [0.4, 0.6, 0.7, 0.75, 0.8, 0.85, 0.9, 1, 1.2],
  ]) {
    const { intervals, reviewed } = trace({
      times,
      move: (t) => ({
        inward: t >= 0.7 && t <= 0.9 ? 0.03 : 0,
        tilt: t === 0.6 || t === 1 ? -0.02 : t === 0.8 ? 0.02 : 0,
      }),
    });
    assert.equal(reviewed, 1);
    assert.deepEqual(intervals, []);
  }
});

test('가림, 발 이동, 좌우 뒤바뀜, 측면과 서기 기준이 없는 구간은 판단을 보류한다', () => {
  for (const change of [
    { hide: 5 },
    { hide: 13 },
    { foot: 0.04 },
    { swap: true },
    { scale: 0.3 },
  ]) {
    const result = trace({
      move: (_, active) => (active ? { inward: 0.04, tilt: 0.02, ...change } : {}),
    });
    assert.equal(result.reviewed, 0);
    assert.deepEqual(result.intervals, []);
  }
  const missing = trace({ move: (t, active) => (active ? { inward: 0.04 } : { hide: 5 }) });
  assert.equal(missing.reviewed, 0);
  assert.equal(missing.scenes.length, 1);
});

test('어깨·발목 가림, 사선처럼 좁은 구도와 발 이동의 재촬영 안내를 구분한다', () => {
  for (const [change, reason] of [
    [{ hide: 5 }, 'hidden'],
    [{ hide: 15 }, 'hidden'],
    [{ scale: 0.3 }, 'view'],
    [{ foot: 0.04 }, 'feet'],
  ]) {
    const { decisions } = trace({ move: (_, active) => (active ? change : {}) });
    assert.deepEqual(decisions, [{ t: 0.8, issue: reason, windows: [] }]);
  }
});

test('한 프레임의 가림도 연결하지 않고 평행 이동과 고정 기울기에 반응하지 않는다', () => {
  assert.deepEqual(
    trace({ move: (t, active) => (active ? { hide: t === 0.8 ? 13 : null, inward: 0.04 } : {}) })
      .intervals,
    [],
  );
  const { reviewed, intervals } = trace({ move: (t) => ({ offset: t / 10, tilt: 0.016 }) });
  assert.equal(reviewed, 1);
  assert.deepEqual(intervals, []);
});

test('앞 동작의 구간이 다음 동작으로 이어지거나 두 번 잡히지 않는다', () => {
  const first = trace({ move: (t, active) => (active ? { inward: 0.04 } : {}) });
  const second = trace({ move: (t, active) => (active ? { tilt: 0.02 } : {}) });
  const samples = [
    ...first.samples,
    ...second.samples.map((frame) => ({ ...frame, t: frame.t + 1.8 })),
  ];
  const scenes = findBottoms(samples);
  const { reviewed, intervals } = findIntervals(samples, standingSeries(samples, 1), scenes, 1);
  assert.equal(reviewed, 2);
  assert.deepEqual(
    intervals.map((run) => run.mode),
    ['knees', 'balance'],
  );
  assert.ok(intervals[0].end < intervals[1].start);
});
