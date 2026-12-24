import { test } from 'node:test';
import assert from 'node:assert/strict';
import { measurePose, poseAt } from '../motion.js';
import { measureForm, standingAt, standingSeries } from '../measurements.js';

// 세로 화면에서 다리 길이의 10%를 옮겨도 같은 값이 나오는지 확인할 수 있도록
// 가로 좌표를 원본 화면 비율로 정규화한다.
function standing(aspect = 1) {
  const p = Array(17).fill(null);
  for (const [index, y] of [
    [5, 0.2],
    [11, 0.4],
    [13, 0.6],
    [15, 0.8],
  ]) {
    p[index] = [0.5 + 0.1 / aspect, y, 0.9];
    p[index + 1] = [0.5 - 0.1 / aspect, y, 0.9];
  }
  return p;
}
const close = (actual, expected) =>
  assert.ok(
    Number.isFinite(actual) && Math.abs(actual - expected) < 1e-6,
    actual + ' ≠ ' + expected,
  );
const sample = (points, t = 0, aspect = 1) => measurePose(t, points, aspect);
function baseline(aspect = 1) {
  const p = standing(aspect);
  return standingSeries([sample(p, 0, aspect), sample(p, 0.2, aspect)], aspect)[1];
}

test('세로·가로에서 같은 무릎·고관절 내각과 상체의 수직 기준 각도를 계산한다', () => {
  for (const aspect of [9 / 16, 1, 16 / 9]) {
    const p = standing(aspect);
    const upright = measureForm(p, aspect, null);
    close(upright.left.hip, 180);
    close(upright.right.knee, 180);
    close(upright.torso, 0);
    p[13] = [p[11][0] + 0.1 / aspect, 0.4, 1];
    p[15] = [p[13][0], 0.6, 1];
    let f = measureForm(p, aspect, null);
    close(f.left.knee, 90);
    close(f.left.hip, 90);
    p[5][0] += 0.1 / aspect;
    p[6][0] += 0.1 / aspect;
    f = measureForm(p, aspect, null);
    close(f.torso, (Math.atan(0.5) * 180) / Math.PI);
    close(f.left.hip, 90 - f.torso);
  }
});
test('다리 길이에 대한 좌우 무릎 이동과 초기 무릎 간격 변화를 구별한다', () => {
  for (const aspect of [9 / 16, 16 / 9]) {
    const p = standing(aspect);
    p[13][0] -= 0.04 / aspect;
    p[14][0] += 0.04 / aspect;
    const f = measureForm(p, aspect, baseline(aspect));
    close(f.left.travel, -10);
    close(f.right.travel, 10);
    close(f.spacing, -40);
    close(f.left.startX, standing(aspect)[13][0]);
    for (const point of p) if (point) point[0] += 0.02;
    const shifted = measureForm(p, aspect, baseline(aspect));
    close(shifted.left.travel, f.left.travel);
    close(shifted.right.travel, f.right.travel);
  }
});
test('좌우 균형은 화면 수평으로 표시하고 반전 시 높이 방향만 바꾼다', () => {
  const p = standing();
  p[5][1] -= 0.05;
  p[11][1] += 0.05;
  const result = measureForm(p, 1, null);
  close(result.shoulders, (Math.atan(0.25) * 180) / Math.PI);
  close(result.pelvis, -result.shoulders);
  p.forEach((point) => {
    if (point) point[0] = 1 - point[0];
  });
  const mirror = measureForm(p, 1, null);
  close(mirror.shoulders, -result.shoulders);
  close(mirror.pelvis, -result.pelvis);
});
test('관절 신뢰도와 좌우 겹침, 서기 기준 부재, 발 간격 변화가 있으면 해당 비교만 숨긴다', () => {
  const p = standing();
  p[15][2] = 0.12;
  const one = measureForm(p, 1, baseline());
  assert.equal(one.left.knee, null);
  assert.equal(one.left.travel, null);
  assert.equal(one.spacing, null);
  close(one.right.knee, 180);
  close(one.right.travel, 0);
  assert.equal(measureForm(standing(), 1, null).left.travel, null);
  assert.equal(measureForm(null, 1, baseline()), null);
  p[5][0] = p[6][0];
  p[11][0] = p[12][0];
  const side = measureForm(p, 1, null);
  assert.equal(side.shoulders, null);
  assert.equal(side.pelvis, null);
  const shifted = standing();
  shifted[15][0] += 0.1;
  assert.equal(measureForm(shifted, 1, baseline()).spacing, null);
});
test('서기 기준은 연속된 두 관측에서만 생기며 가림과 긴 공백을 건너뛰지 않는다', () => {
  const p = standing();
  const frames = [
    sample(p, 0),
    sample(p, 0.2),
    sample(null, 0.4),
    sample(p, 0.6),
    sample(p, 0.8),
    sample(p, 2),
  ];
  const refs = standingSeries(frames, 1);
  assert.deepEqual(
    refs.map((r) => r?.t ?? null),
    [null, 0.2, null, null, 0.8, null],
  );
  assert.equal(standingAt(frames, refs, 0.1), null);
  assert.equal(standingAt(frames, refs, 0.2).t, 0.2);
  assert.equal(standingAt(frames, refs, 0.65), null);
  assert.equal(poseAt(frames, 1.2), null);
  assert.equal(poseAt(frames, 2.1), p);
});

test('다음 동작 전에 잠깐만 다리를 편 경우 앞 동작의 서기 기준을 재사용하지 않는다', () => {
  const frames = [180, 180, 120, 152, 180, 120].map((bend, i) => ({
    ...sample(standing(), i / 5),
    bend,
  }));
  const refs = standingSeries(frames, 1);
  assert.equal(refs[2].t, 0.2);
  assert.equal(refs[5], null);
});
