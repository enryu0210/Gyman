import assert from 'node:assert/strict';
import test from 'node:test';
import { frontPoints, refineJoints } from '../photo.js';
import { trace } from './trace.mjs';

test('확대 좌표가 크게 다르면 제외하고 골반 중심과 폭을 보존한다', () => {
  const base = frontPoints(...fixture(), 500, 500);
  const zoom = base.map(([x, y, s]) => [x + 0.01, y + 0.01, s]);
  zoom[2][1] += 0.01;
  const outlier = structuredClone(zoom);
  outlier[0][0] += 0.2;
  const result = refineJoints(base, [null, outlier, zoom], 1);
  assert.ok(Math.abs(result[0][0] - base[0][0] - 0.005) < 1e-8);
  assert.equal(result[2][0], base[2][0]);
  assert.equal(result[3][0], base[3][0]);
  assert.ok(Math.abs(result[2][1] + result[3][1] - base[2][1] - base[3][1]) < 1e-8);
});

// 반전 추론은 원본의 x 위치로 환산하고 나면 관절 이름이 바뀐다.
function fixture(options) {
  const { points } = trace(options).samples[0];
  const flip = points.map((_, i) => points[i % 2 ? i + 1 : i - 1]?.slice());
  return [points, flip];
}

test('정면 네 점만 전달하고 촬영 방향을 구분한다', () => {
  const [points, flip] = fixture();
  assert.deepEqual(
    frontPoints(points, flip, 500, 500),
    [5, 6, 11, 12].map((i) => points[i]),
  );
  assert.equal(frontPoints(...fixture({ mirror: -1 }), 500, 500), null);
  assert.equal(frontPoints(points, flip, 100, 500), null);
});

test('가림·프레임 이탈·반전 불일치는 재촬영을 안내한다', () => {
  for (const i of [5, 6, 11, 12, 13, 14, 15, 16]) {
    const [points, flip] = fixture();
    const j = i % 2 ? i + 1 : i - 1;
    flip[j][0] += 0.05;
    assert.equal(frontPoints(points, flip, 500, 500), null);
    // 영상 쪽에서 사전에 걸러지지 않도록 사진 검사 직전의 좌표만 바꾼다.
    flip[j][0] = points[i][0];
    points[i][2] = 0.49;
    assert.equal(frontPoints(points, flip, 500, 500), null);
    points[i][2] = 0.95;
    points[i][0] = flip[j][0] = 1.1;
    assert.equal(frontPoints(points, flip, 500, 500), null);
  }
});

test('옆으로 서거나 상체만 담긴 사진은 보류한다', () => {
  const [points, flip] = fixture();
  points[5][0] = flip[6][0] = points[6][0] + 0.02;
  assert.equal(frontPoints(points, flip, 500, 500), null);
  assert.equal(frontPoints(null, null, 500, 500), null);
});
