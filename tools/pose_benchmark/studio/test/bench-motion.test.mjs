import { test } from 'node:test';
import assert from 'node:assert/strict';
import { verticalMotion, motionCandidates } from '../bench-motion.js';
import { reviewLift } from '../lift-review.js';

// 관절이 없어도 움직임을 재현할 수 있는 단순한 수평 띠로 이동 방향을 확인한다.
function image(y, width = 60) {
  const pixels = new Uint8Array(96 * 96);
  for (let row = y; row < y + 5; row++)
    pixels.fill(180, row * 96 + 18, row * 96 + 18 + width);
  return pixels;
}
const trace = (motions) => motions.map((motion, i) => ({motion, t: i / 5}));

test('좌우 여러 칸의 이동을 확인하고 작은 흔들림은 버린다', () => {
  assert.equal(verticalMotion(image(25), image(30)), 1);
  assert.equal(verticalMotion(image(30), image(25)), -1);
  assert.equal(verticalMotion(image(25), image(25)), 0);
  assert.equal(verticalMotion(image(25,4), image(30,4)), 0);
});

test('반전 시점은 수동 확인만 가능하고 자동 각도와 코멘트를 비운다', () => {
  const samples = trace([1,1,1,0,-1,-1,-1,1,1,1,-1,-1]);
  const rows = reviewLift('bench', samples, 1);
  assert.deepEqual(rows.map((r) => r.time), [400,1800]);
  assert.ok(rows.every(r => r.kind === 'benchMotion' && r.guidance && !r.draft && r.measured === null));
  assert.deepEqual(reviewLift('deadlift', samples, 1), []);
});

test('화면 이동과 시간 단절, 서서 하는 운동을 벤치프레스 후보에 넣지 않는다', () => {
  assert.deepEqual(motionCandidates(trace([1,1,1,null,-1,-1])), []);
  const samples = trace([1,1,1,-1,-1]);
  const points = Array(17).fill([0.5,0.7,0.8]);
  points[5] = [0.5,0.3,0.8];
  assert.deepEqual(motionCandidates(samples.map(s=>({...s,points}))), []);
  samples[3].t += 1;
  assert.deepEqual(motionCandidates(samples), []);
});
