import { test } from 'node:test';
import assert from 'node:assert/strict';
import { findBottoms, measurePose, poseAt } from '../motion.js';

const still = [0.43, 174];
const bottom = [0.61, 92];
const rising = [0.52, 126];
const movement = [still, [0.49, 138], [0.57, 110], bottom, rising, still];
const sequence = (poses) =>
  poses.map(([hip, bend], index) => ({ hip, bend, leg: 0.85 - hip, t: index / 5 }));

test('가장 낮은 골반을 한 동작당 하나만 선택하고 상승이 보인 마지막 동작도 남긴다', () => {
  const frames = sequence([...movement, ...movement.slice(0, -1)]);
  assert.deepEqual(
    findBottoms(frames).map((f) => f.t),
    [0.6, 1.8],
  );
});

test('정지, 하강 중에 끝난 영상과 가림 전후의 잘못된 연결을 제외한다', () => {
  for (const track of [
    [still, still, still, still],
    movement.slice(0, 4),
    [still, [0.44, 120], [0.45, 110], [0.44, 125], still],
    [still, [0.54, 112], [null, null], bottom, rising, still],
    [bottom, bottom, bottom, rising, still],
  ])
    assert.deepEqual(findBottoms(sequence(track)), []);
});

test('한 번 길게 앉아 있는 동안 작은 높이 변화로 장면을 나누지 않는다', () => {
  const track = sequence([still, [0.53, 123], bottom, [0.6, 94], bottom, bottom, rising, still]);
  assert.equal(findBottoms(track).length, 1);
});

test('세로 영상의 실제 픽셀 비율과 낮은 신뢰도를 반영한다', () => {
  const points = Array(17).fill(null);
  for (const i of [5, 6]) points[i] = [0.5, 0.2, 0.99];
  points[11] = points[12] = [0.5, 0.4, 1];
  points[13] = [0.7, 0.5, 1];
  points[15] = [0.5, 0.6, 1];
  assert.ok(Math.abs(measurePose(1, points, 0.5).bend - 90) < 1e-6);
  points[15][2] = 0.01;
  assert.equal(measurePose(1, points, 0.5).hip, null);
});

test('인접한 두 프레임 사이만 보간하고 누락된 자세를 채우지 않는다', () => {
  const a = { t: 0, points: [[0.1, 0.2, 1]] };
  const b = { t: 0.2, points: [[0.3, 0.4, 1]] };
  assert.equal(poseAt([a, b], 0.1)[0][0], 0.2);
  assert.equal(poseAt([a, { t: 0.2, points: null }], 0.1), null);
  assert.equal(poseAt([], 0.1), null);
  assert.equal(poseAt([a, { ...b, t: 0.55 }], 0.3), null);
});
