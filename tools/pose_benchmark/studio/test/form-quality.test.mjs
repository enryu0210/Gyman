import assert from 'node:assert/strict';
import { test } from 'node:test';
import { pairProbe } from '../analysis.js';
import { checkShoulders } from '../tracking.js';
import { findIntervals } from '../intervals.js';
import { standingSeries } from '../measurements.js';
import { trace } from './trace.mjs';

// 같은 최저점과 하강 시간에서 한 종류의 오차만 주입해 판정 원인을 구분한다.
function evaluate(change, options = {}) {
  const { samples, scenes } = trace(options);
  for (const frame of samples) {
    if (frame.t >= 0.4 && frame.t <= 1.2) change(frame.points, frame.t);
  }
  const aspect = options.aspect ?? 1;
  return findIntervals(samples, standingSeries(samples, aspect), scenes, aspect);
}

test('양발 폭과 무릎 폭이 함께 변해도 무릎 모임으로 표시하지 않는다', () => {
  // 양발 폭도 15% 감소한다. 발목 대비 폭 감소는 약 14%다.
  const result = evaluate((p) => {
    p[13][0] -= 0.031;
    p[14][0] += 0.022;
    p[15][0] -= 0.012;
    p[16][0] += 0.018;
  });
  assert.equal(result.reviewed, 1);
  assert.deepEqual(result.intervals, []);
});

test('한쪽만 지속적으로 안쪽에 들어오는 무릎도 좌우 반전과 관계없이 찾는다', () => {
  for (const mirror of [-1, 1]) {
    const result = evaluate((p) => { p[13][0] -= mirror * 0.05; }, { mirror });
    assert.deepEqual(result.intervals.map((r) => r.mode), ['knees']);
  }
});

test('카메라 기울기와 발목선만 기운 경우를 골반 변화로 오인하지 않는다', () => {
  for (const mirror of [-1, 1]) {
    for (const indices of [[5, 6, 11, 12, 13, 14, 15, 16], [15, 16]]) {
      const result = evaluate((p) => {
        for (const i of indices) p[i][1] += (p[i][0] - 0.5) * 0.15;
      }, { mirror });
      assert.equal(result.reviewed, 1);
      assert.deepEqual(result.intervals, []);
    }
  }
});

test('최저점에서만 보이는 저신뢰 관절과 몸통 회전을 구분하고 양옆으로 대체하지 않는다', () => {
  for (const [reason, change] of [
    ['weak', (p) => { p[13][2] = 0.42; }],
    ['turned', (p) => { p[6][1] += 0.14; }],
    ['turned', (p) => {
      for (const i of [5, 6, 11, 12]) p[i][0] = 0.5 + (p[i][0] - 0.5) * 0.7;
    }],
  ]) {
    const result = evaluate((p, t) => { if (t === 0.8) change(p); },
      { times: [0.4, 0.6, 0.7, 0.75, 0.8, 0.85, 0.9, 1, 1.2] });
    assert.equal(result.decisions[0].issue, reason);
    assert.equal(result.reviewed, 0);
    assert.deepEqual(result.intervals, []);
  }
});

test('서기 직전의 한 표본이 흔들려도 같은 동작에서 확인한 안정적인 기준을 유지한다', () => {
  const { samples } = trace();
  const third = structuredClone(samples[1]);
  third.t = 0.4;
  third.points[11][1] += 0.02;
  const refs = standingSeries([...samples.slice(0, 2), third], 1);
  assert.equal(refs[2], refs[1]);
});

test('다른 사람의 골반이나 불확실한 두 번째 추정으로 어깨를 채우지 않는다', () => {
  const { points } = trace().samples[0];
  const second = structuredClone(points);
  points[5][2] = 0.36;
  assert.equal(checkShoulders(points, second, 1)[5], second[5]);
  second[5][2] = 0.45;
  assert.equal(checkShoulders(points, second, 1)[5], points[5]);
  second[5][2] = 0.9;
  second[12][0] += 0.1;
  assert.equal(checkShoulders(points, second, 1), points);
});

test('중앙과 바깥쪽 탐색을 번갈아 하고 의심 직후에는 동일 영역부터 확인한다', () => {
  assert.equal(pairProbe(0, 20, null), 'wide');
  assert.equal(pairProbe(4, 20, null), 'inner');
  assert.equal(pairProbe(5, 20, 'inner'), 'inner');
  assert.equal(pairProbe(5, 20, null), null);
  assert.equal(pairProbe(18, 20, null), 'wide');
  assert.equal(pairProbe(19, 20, 'wide'), 'wide');
});
