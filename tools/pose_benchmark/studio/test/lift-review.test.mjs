import { test } from 'node:test';
import assert from 'node:assert/strict';
import { reviewLift } from '../lift-review.js';
import { reviewSquats } from '../squat-review.js';
import { annotate } from '../squat-metrics.js';
import { trace } from './trace.mjs';
import { advice } from '../intervals.js';

// 합성 좌표는 상태 전환과 단위 검사용이다. 실제 모델의 사람 인식 정확도는 검증하지 않는다.
function frame(kind, low, t, mirror = false) {
  const points = Array(17).fill(null);
  const set = (i, x, y) => { points[i] = [mirror ? 1 - x : x, y, 0.95]; };
  for (const i of [11, 12]) {
    if (kind === 'bench') {
      set(i, 0.65, 0.55);
      set(i-6, 0.35, 0.55);
      set(i-4, low ? 0.5 : 0.35, low ? 0.56 : 0.38);
      set(i-2, low ? 0.5 : 0.35, low ? 0.38 : 0.19);
    } else if (kind === 'deadlift') {
      set(i-6, low ? 0.6 : 0.4, low ? 0.41 : 0.18);
      set(i-2, 0.5, low ? 0.78 : 0.53);
      set(i, low ? 0.33 : 0.4, low ? 0.54 : 0.45);
      set(i+2, low ? 0.47 : 0.4, 0.66);
      set(i+4, 0.4, 0.9);
    } else {
      set(i-6, 0.45, low ? 0.34 : 0.15);
      set(i, 0.45, low ? 0.61 : 0.43);
      set(i+2, low ? (i === 11 ? 0.67 : 0.35) : 0.45, 0.65);
      set(i+4, low ? (i === 11 ? 0.67 : 0.15) : 0.45, 0.9);
    }
  }
  return { t, points };
}
for (const kind of ['bench', 'deadlift', 'lunge']) {
  const cycle = (mirror) => [false, true, true, false].map((low,i) =>
    frame(kind, low, i * 0.2, mirror));
  test(kind + ' 측면에서 반전과 무관하게 한 번만 검토한다', () => {
    for (const mirror of [false, true]) {
      const result = reviewLift(kind, cycle(mirror), 1);
      assert.equal(result.length, 1);
      assert.equal(result[0].kind, kind);
      assert.ok(result[0].draft && result[0].target);
      assert.equal(result[0].time, 200);
    }
  });
  test(kind + ' 미완료·가림·시간 단절을 세지 않는다', () => {
    assert.deepEqual(reviewLift(kind, cycle().slice(0, 3), 1), []);
    const frames = cycle();
    frames[2].points[5][2] = 0;
    assert.deepEqual(reviewLift(kind, frames, 1), []);
    const gap = cycle();
    gap[3].t = 2;
    assert.deepEqual(reviewLift(kind, gap, 1), []);
  });
}
test('스쿼트 정면은 표시된 부위만 차감하고 가림은 보류한다', () => {
  for (const [change, expected] of [[{}, /2\/2/], [{inward: 0.04}, /1\/2/],
      [{inward: 0.04, tilt: 0.02}, /0\/2/], [{hide: 13}, /보류/]]) {
    const r = trace({move: (_,active) => active ? change : {}});
    const rows = reviewSquats(r.decisions, r.intervals, r.samples, advice);
    for (const row of rows) assert.match(row.target, expected);
  }
});
test('측면 깊이는 무릎 높이 근처에서 판정을 보류한다', () => {
  for (const [y, expected] of [[0.52, /기준 충족/], [0.59, /보류/], [0.67, /미충족/]]) {
    const { scenes } = trace();
    const p = scenes[0].points;
    for (const i of [5, 11, 13, 15]) p[i][0] = p[i+1][0] = i === 13 ? 0.65 : 0.5;
    p[13][1] = p[14][1] = y;
    const rows = [{time: 800, detail: ''}];
    annotate(rows, scenes, 1, null, [], true);
    assert.match(rows[0].target, expected);
  }
});
