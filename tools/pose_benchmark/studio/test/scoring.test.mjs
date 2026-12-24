import { test } from 'node:test';
import assert from 'node:assert/strict';
import { emptyLabels, complete, addRange, compareLabels } from '../scoring.js';
import { combineMirrored } from '../tracking.js';

const result = (intervals = []) => ({
  intervals,
  reviewed: 1,
  decisions: [
    { windows: [{ start: 0, end: 4 }], t: 2, issue: null },
    { windows: [], t: 6, issue: 'hidden' },
  ],
});
const knee = (start, end) => ({ mode: 'knees', start, end });
test('표시 전과 해당 없음, 판단 불가는 서로 다른 평가 상태다', () => {
  const labels = emptyLabels();
  assert.equal(complete(labels), false);
  assert.throws(() => compareLabels(labels, result(), 8));
  labels.knees.status = 'none';
  labels.balance.status = 'unknown';
  assert.equal(complete(labels), true);
  const scores = compareLabels(labels, result([knee(0, 1)]), 8).scores;
  assert.equal(scores.balance, null);
  assert.equal(scores.knees.extras.length, 1);
  assert.equal(scores.knees.recall, null);
  assert.equal(scores.knees.precision, 0);
  assert.equal(compareLabels(labels, result(), 8).scores.knees.timeIoU, null);
});
test('두 현상과 겹침률 50% 경계를 구분하고 같은 자동 구간을 중복 집계하지 않는다', () => {
  const labels = emptyLabels();
  for (const t of [1, 2, 5]) addRange(labels, 'knees', t, t + 1, 8);
  addRange(labels, 'balance', 1, 2, 8);
  const found = result([knee(1, 3), knee(3.5, 4), { mode: 'balance', start: 1, end: 2 }]);
  const { knees, balance } = compareLabels(labels, found, 8).scores;
  assert.equal(knees.hits, 1);
  assert.equal(knees.precision, 0.5);
  assert.equal(knees.recall, 1 / 3);
  assert.equal(knees.timeIoU, 2 / 3.5);
  assert.deepEqual(
    knees.misses.map((m) => m.unobserved),
    [false, true],
  );
  assert.equal(balance.timeIoU, 1);
  assert.equal(balance.hits, 1);
});
test('가림 시간은 자동 판정에서 제외하며 역순·범위 밖·중복 입력은 거절한다', () => {
  const labels = emptyLabels();
  labels.balance.status = 'none';
  addRange(labels, 'excluded', 2, 4, 6);
  assert.throws(() => addRange(emptyLabels(), 'excluded', 0, 6, 6), /판단 불가/);
  for (const [start, end] of [
    [2, 1],
    [1, 1],
    [-1, 2],
    [1, 7],
    [1, 3],
    [NaN, 2],
  ]) {
    assert.throws(() => addRange(labels, 'knees', start, end, 6));
  }
  addRange(labels, 'knees', 1, 2, 6);
  assert.throws(() => addRange(labels, 'knees', 1.5, 2, 6));
  assert.throws(() => addRange(labels, 'excluded', 1, 1.5, 6));
  const { knees } = compareLabels(labels, result([knee(1, 3), knee(3, 4)]), 6).scores;
  assert.equal(knees.hits, 1);
  assert.equal(knees.ignored, 1);
  assert.equal(knees.timeIoU, 1);
  assert.equal(knees.extras.length, 0);
});
test('반전 추정은 좌우 관절을 다시 맞추고 불확실하거나 동떨어진 위치를 섞지 않는다', () => {
  const p = Array.from({ length: 17 }, () => [0.4, 0.5, 0.85]);
  const q = p.map((point) => point.slice());
  q[14] = [0.44, 0.5, 0.9];
  q[12] = [0.49, 0.5, 0.9];
  q[16] = [0.41, 0.5, 0.1];
  const combined = combineMirrored(p, q, 1);
  assert.ok(Math.abs(combined[13][0] - 0.42) < 1e-6);
  assert.equal(combined[11], p[11]);
  assert.equal(combined[15], p[15]);
});
