import { test } from 'node:test';
import assert from 'node:assert/strict';
import { framing, createStability } from '../live-stability.js';
import { anchors, alignment } from '../live-reference.js';

test('이전 사진의 어깨와 발목 간격, 중앙선과 화면 높이를 맞춘다', () => {
  const points = standing();
  const target = anchors(points);
  assert.equal(alignment(null, points), null);
  assert.equal(alignment(target, points), null);
  assert.equal(alignment(target, standing(0.08)), 'left');
  assert.equal(alignment(target, standing(-0.08)), 'right');
  for (const [scale, shift, expected] of [[0.8, 0, 'nearer'], [1.2, 0, 'farther'],
    [1, 0.06, 'up'], [1, -0.06, 'down']]) {
    assert.equal(alignment(target, points.map(([x, y]) => [x, y * scale + shift])), expected);
  }
});

test('구도가 어긋나면 누적한 정지 시간을 버린다', () => {
  const camera = createStability('front');
  for (let t = 0; t < 2000; t += 200) camera.sample(standing(), 1, t);
  assert.equal(camera.sample(standing(), 1, 2000, false, 'left').stage, 'left');
  assert.equal(camera.sample(standing(), 1, 2200).elapsed, 0);
});

// 실제 회원 사진 없이 판정 경계와 촬영 횟수를 반복 검사한다.
function standing(dx = 0) {
  return [
    [0.5, 0.19],
    [0.52, 0.18],
    [0.48, 0.18],
    [0.55, 0.19],
    [0.45, 0.19],
    [0.6, 0.29],
    [0.4, 0.29],
    [0.63, 0.41],
    [0.37, 0.41],
    [0.64, 0.54],
    [0.36, 0.54],
    [0.57, 0.51],
    [0.43, 0.51],
    [0.57, 0.69],
    [0.43, 0.69],
    [0.57, 0.87],
    [0.43, 0.87],
  ].map(([x, y]) => [x + dx, y, 0.8]);
}
const aspect = 9 / 16;
const check = (p) => framing(p, aspect, 'front');

test('정면·측면·후면 방향이 맞을 때만 전신을 인정한다', () => {
  const front = standing();
  const back = front.map(([x, y, s]) => [1 - x, y, s]);
  for (const i of [0, 1, 2]) back[i][2] = 0.1;
  const side = front.map(([x, y, s]) => [0.5 + (x - 0.5) * 0.18, y, s]);
  side[9][2] = 0.1;
  assert.equal(check(front), 'ready');
  assert.equal(framing(back, aspect, 'back'), 'ready');
  assert.equal(framing(side, aspect, 'side'), 'ready');
  assert.equal(check(back), 'direction');
  assert.equal(framing(standing(), aspect, 'side'), 'direction');
  assert.equal(framing(standing(), aspect, 'back'), 'direction');
});
test('얼굴이나 손목·무릎·발목이 안 보이거나 신뢰도가 낮으면 보류한다', () => {
  for (const i of [5, 6, 9, 10, 11, 12, 13, 14, 15, 16]) {
    const p = standing();
    p[i][2] = 0.38;
    assert.equal(check(p), 'body');
  }
  const p = standing();
  for (let i = 0; i < 5; i++) p[i][2] = 0;
  assert.equal(check(p), 'body');
  assert.equal(check(null), 'body');
});
test('머리·발끝 여백, 중앙, 서 있는 자세, 화면 속 크기를 확인한다', () => {
  for (const [index, y] of [
    [15, 0.95],
    [1, 0.07],
  ]) {
    const p = standing();
    p[index][1] = y;
    assert.equal(check(p), 'margin');
  }
  assert.equal(check(standing(0.18)), 'center');
  const p = standing();
  p[13][1] = 0.55;
  assert.equal(check(p), 'stand');
  assert.equal(check(standing().map(([x, y, s]) => [x, 0.12 + 0.71 * y, s])), 'closer');
});
test('작은 인식 편차는 허용하고 2초 경과 시 단 한 장만 촬영한다', () => {
  const guide = createStability('front');
  const shots = [];
  for (let t = 0; t <= 4500; t += 200) {
    const state = guide.sample(standing(0.005 * Math.sin(t)), aspect, t);
    if (state.capture) shots.push(t);
  }
  assert.deepEqual(shots, [2000]);
});
test('몸 전체가 서서히 이동하거나 손·무릎·머리만 움직여도 다시 센다', () => {
  const guide = createStability('front');
  for (let i = 0; i < 5; i++) guide.sample(standing(i * 0.006), aspect, i * 200);
  assert.equal(guide.sample(standing(0.03), aspect, 1000).stage, 'moving');
  for (const i of [0, 9, 13]) {
    const p = standing();
    p[i][1] += 0.05;
    guide.sample(standing(), aspect, 1200);
    assert.deepEqual(guide.sample(p, aspect, 1400), {
      stage: 'moving',
      elapsed: 0,
      capture: false,
    });
  }
});
test('다인·검출 누락 후 첫 정상 프레임부터 다시 2초가 필요하다', () => {
  for (const multiple of [true, false]) {
    const guide = createStability('front');
    for (let i = 0; i < 10; i++) guide.sample(standing(), aspect, i * 200);
    assert.equal(
      guide.sample(multiple ? standing() : null, aspect, 2000, multiple).stage,
      multiple ? 'multiple' : 'body',
    );
    assert.equal(guide.sample(standing(), aspect, 2200).elapsed, 0);
    for (let i = 1; i < 10; i++)
      assert.equal(guide.sample(standing(), aspect, 2200 + i * 200).capture, false);
    assert.equal(guide.sample(standing(), aspect, 4200).capture, true);
  }
});
test('같은 시간·처리 공백·느린 6프레임만으로 촬영하지 않는다', () => {
  const guide = createStability('front');
  for (const t of [0, 400, 800, 1200, 1600, 2000])
    assert.equal(guide.sample(standing(), aspect, t).capture, false);
  for (const t of [2000, 2000, 3400, 3200, NaN])
    assert.equal(guide.sample(standing(), aspect, t).elapsed, 0);
});
