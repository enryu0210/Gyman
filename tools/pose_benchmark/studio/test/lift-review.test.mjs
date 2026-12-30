import { test } from 'node:test';
import assert from 'node:assert/strict';
import { createTracker } from '../tracking.js';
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

test('하강을 놓친 런지의 복귀 후보는 최저점 점수와 초안을 만들지 않는다', () => {
  const frames = [true,true,false].map((low,i) => frame('lunge',low,i/5));
  const [row] = reviewLift('lunge', frames, 1);
  assert.match(row.guidance, /내려가는/);
  assert.equal(row.measured, null);
  assert.equal(row.draft, null);
});

test('다른 운동은 목표 범위에 사용할 관절 각도를 수치로 제공한다', () => {
  for (const kind of ['bench','deadlift','lunge']) {
    const frames = [false,true,true,false].map((low,i) => frame(kind,low,i/5));
    const [row] = reviewLift(kind, frames, 1);
    assert.ok(Number.isFinite(row.measured));
  }
});

test('실시간 좌표 배열과 영상 분석용 시각 표본은 같은 추적기에서 공존한다', async (t) => {
  // 캔버스 대신 입력 모양만 재현한다. 영상 경로의 반환 형식이 바뀌면 즉시 검출한다.
  const ctx = { fillRect() {}, drawImage() {}, getImageData: () => ({ data: [] }) };
  const before = globalThis.document;
  globalThis.document = { createElement: () => ({ getContext: () => ctx }) };
  t.after(() => {
    if (before === undefined) delete globalThis.document;
    else globalThis.document = before;
  });
  const input = Array.from({length: 17}, () => [0.375,0.5,0.1]);
  const track = createTracker({videoWidth:192,videoHeight:256}, async () => input);
  assert.deepEqual(await track.fullFrame(), input);
  assert.deepEqual(await track.exerciseFrame(1.25,'bench'), {t:1.25,points:input});
});

test('빠른 데드리프트는 일어선 두 장이 확인될 때만 수동 후보로 남긴다', () => {
  const frames = [true, false, false].map((low, i) => frame('deadlift', low, i / 5));
  assert.deepEqual(reviewLift('deadlift', frames.slice(0,2), 1), []);
  const [row] = reviewLift('deadlift', frames, 1);
  assert.ok(row.guidance);
  assert.equal(row.measured, null);
  assert.equal(row.draft, null);
  frames[2].t = 1;
  assert.deepEqual(reviewLift('deadlift', frames, 1), []);
});

test('런지에서만 발목이 약한 장면을 다시 보고 다른 위치의 골반을 거른다', async (t) => {
  const before = globalThis.document;
  const ctx = {fillRect(){},drawImage(){},getImageData:()=>({data:[]})};
  globalThis.document = {createElement:()=>({getContext:()=>ctx})};
  t.after(() => {
    if (before === undefined) delete globalThis.document;
    else globalThis.document = before;
  });
  for (const shifted of [false,true]) {
    let count = 0;
    const track = createTracker({videoWidth:192,videoHeight:256}, async () => {
      count++;
      const points = Array.from({length:17}, () => [0.5,0.5,0.8]);
      points[0][1] = 0.2;
      points[15][0] = 0.25;
      points[16][0] = 0.75;
      points[15][1] = points[16][1] = 0.8;
      points[15][2] = count < 3 ? 0.42 : 0.8;
      if (shifted && count === 3) points[11][1] = 0.8;
      return points;
    });
    const result = await track.exerciseFrame(2, 'lunge');
    assert.equal(count, 3);
    assert.equal(result.points[15][2], shifted ? 0.42 : 0.8);
  }
});

for (const kind of ['bench','deadlift']) {
  test(kind + ' 좌우 손목이 번갈아 가려진 두 반복을 각각 한 번씩 남긴다', () => {
    const frames = [false,true,true,false,false,true,true,false].map((low,i) => {
      const sample = frame(kind,low,i*0.2);
      sample.points[i<4 ? 9 : 10][2]=0;
      return sample;
    });
    assert.deepEqual(reviewLift(kind,frames,1).map(row=>row.time),[200,1000]);
  });
}
