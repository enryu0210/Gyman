import { measurePose, visible } from './motion.js';

// 측면에서는 양쪽 다리가 겹쳐 좌우 반전에 따라 위치가 흔들린다.
// 같은 관절로 확인되는 가까운 점만 평균내고 가려진 점은 복원하지 않는다.
export function combineMirrored(points, mirrored, aspect) {
  return points.map((p, index) => {
    if (index < 11) return p;
    const q = mirrored[index % 2 ? index + 1 : index - 1];
    if (!visible(p) || !visible(q) || Math.hypot((p[0] - q[0]) * aspect, p[1] - q[1]) > 0.055)
      return p;
    return [(p[0] + q[0]) / 2, (p[1] + q[1]) / 2, Math.min(p[2], q[2])];
  });
}

export function checkShoulders(points, second, aspect) {
  // 확대 범위를 바꿔도 같은 사람의 골반과 같은 쪽 어깨를 찾았을 때만 보완한다.
  const agrees = (i) => visible(second[i]) && points[i]?.[2] >= 0.3 &&
    Math.hypot((points[i][0] - second[i][0]) * aspect, points[i][1] - second[i][1]) < 0.035;
  if (![5, 6, 11, 12].every(agrees)) return points;
  return points.map((p, i) =>
    (i === 5 || i === 6) && p[2] < 0.45 && second[i][2] >= 0.5 ? second[i] : p);
}

// 휴대폰 브라우저 중에는 워커에서 캔버스를 만들지 못하는 경우가 있다.
// 화면에서 192×256으로 줄인 뒤 픽셀 버퍼의 소유권만 워커에 넘긴다.
export function createTracker(video, inferPixels) {
  const width = 192,
    height = 256;
  const input = document.createElement('canvas');
  input.width = width;
  input.height = height;
  const ctx = input.getContext('2d', { willReadFrequently: true });
  if (!ctx) throw new Error('영상 처리 공간이 부족해요. 다른 창을 닫고 다시 시도해 주세요.');
  // 사진도 영상과 같은 축척·여백을 써야 화면에 표시할 때 원본 좌표가 맞는다.
  const w = video.videoWidth ?? video.naturalWidth ?? video.width,
    h = video.videoHeight ?? video.naturalHeight ?? video.height;
  const original = { x: w / 2, y: h / 2, width: w, height: h };
  let previous;

  async function predict(region, mirror = false) {
    const scale = Math.min(width / region.width, height / region.height);
    const left = width / 2 - region.x * scale,
      top = height / 2 - region.y * scale;
    ctx.fillRect(0, 0, width, height);
    if (mirror) ctx.setTransform(-1, 0, 0, 1, width, 0);
    ctx.drawImage(video.current ?? video, left, top, w * scale, h * scale);
    if (mirror) ctx.resetTransform();
    const points = await inferPixels(ctx.getImageData(0, 0, width, height).data);
    return points.map(([x, y, s]) => [
      ((mirror ? 1 - x : x) * width - left) / scale / w,
      (y * height - top) / scale / h,
      s,
    ]);
  }
  async function infer(t, region, refine = false) {
    const points = await predict(region);
    const pose = measurePose(t, points, w / h);
    const sideView =
      (Math.abs(points[15][0] - points[16][0]) * w) / h < 0.08 &&
      (Math.abs(points[5][0] - points[6][0]) * w) / h < 0.095;
    if (!refine || !sideView || !(pose.bend < 135)) return pose;
    const combined = combineMirrored(points, await predict(region, true), w / h);
    const corrected = measurePose(t, combined, w / h);
    return corrected.points ? corrected : pose;
  }

  function follow(pose) {
    // 손발이 움직일 여유를 두고 직전에 찾은 사람 주변만 확대한다.
    const points = pose.points.filter(visible);
    const xs = points.map((p) => p[0] * w),
      ys = points.map((p) => p[1] * h);
    // 상체가 흐려진 동안 다리만 확대하면 다음 프레임에서 어깨를 다시 찾기 어렵다.
    if (!visible(pose.points[5]) || !visible(pose.points[6])) {
      ys.push((pose.hip - Math.max(0.25, pose.leg)) * h);
    }
    const x1 = Math.min(...xs),
      x2 = Math.max(...xs),
      y1 = Math.min(...ys),
      y2 = Math.max(...ys);
    return {
      x: (x1 + x2) / 2,
      y: (y1 + y2) / 2,
      width: (x2 - x1) * 1.55,
      height: (y2 - y1) * 1.55,
    };
  }

  async function track(t, anchor) {
    // 재탐색은 직전 영상 끝의 좌표 대신 이 장면의 1차 측정 위치에서 시작한다.
    const last = anchor ?? previous;
    let result;
    if (last?.points && Math.abs(t - last.t) < 0.31)
      result = await infer(t, follow(last), !!anchor);
    if (!result?.points) {
      result = await infer(t, original);
      if (result.points) {
        const close = await infer(t, follow(result));
        if (close.points) result = close;
      }
    }
    previous = result;
    const p = result.points;
    // 어깨가 모호한 정면 후보만 같은 프레임에서 다시 본다. 보완값으로 다음 추적 영역을 이동하지 않는다.
    if (p && [5, 6, 11, 12, 13, 14, 15, 16].every((i) => p[i]?.[2] >= 0.3) &&
        Math.abs(p[11][0] - p[12][0]) * w / h > 0.055 &&
        Math.min(p[5][2], p[6][2]) < 0.45) {
      const region = follow(result);
      const second = await predict({ ...region, width: region.width * 0.82, height: region.height * 0.82 });
      return { ...result, points: checkShoulders(p, second, w / h) };
    }
    return result;
  }
  // 누운 자세는 골반이 어깨보다 아래에 있어야 하는 스쿼트 추적 조건을 쓸 수 없다.
  track.exerciseFrame = async (t, kind) => {
    const first = await predict(original);
    const anchors = first.filter((q) => visible(q));
    if (anchors.length < 5) return { t, points: first };
    // 작은 전신을 확대하되 같은 사람의 골반 위치가 유지되는 경우에만 대체한다.
    const region = follow({ points: first, hip: first[11][1], leg: 0.3 });
    if (region.width < 16 || region.height < 16) return { t, points: first };
    const close = await predict({ ...region, width: region.width * 0.82, height: region.height * 0.82 });
    const reliable = (p) => {
      const core = [5, 6, 11, 12];
      const limb = (i) => kind === 'bench' ? [7+i, 9+i] :
        kind === 'lunge' ? [13,14,15,16] : [9+i,13+i,15+i];
      const score = (i) => Math.min(...core.concat(limb(i)).map((n) => visible(p[n]) ? p[n][2] : 0));
      return Math.max(score(0), score(1));
    };
    const stable = [11,12].every((i) => Math.hypot(
      (first[i][0]-close[i][0])*w/h, first[i][1]-close[i][1]) < 0.1);
    let points = stable && reliable(close) > reliable(first) ? close : first;
    // 런지 하단에서 뒷발이 확대 영역 밖으로 나가면 같은 시각을 더 넓게 본다.
    // 시간상 이웃의 관절을 복사하지 않고 양쪽 골반이 유지되는 경우만 채택한다.
    if (kind === 'lunge' && reliable(points) < 0.55) {
      const wide = await predict({ ...region, width: region.width * 1.12, height: region.height * 1.12 });
      const sameHips = [11, 12].every((i) => Math.hypot(
        (points[i][0] - wide[i][0]) * w / h, points[i][1] - wide[i][1]) < 0.1);
      if (sameHips && reliable(wide) > reliable(points)) points = wide;
    }
    return { t, points };
  };
  // 단일 인물 모델은 여러 명이 있어도 한 벌의 관절을 반환한다. 좌우를 따로
  // 관측해 서로 떨어진 두 전신이 보이는 경우에만 복수 인물 후보로 취급한다.
  track.hasPair = async (inner = false) => {
    const centers = [];
    // 영상에서는 안쪽으로 겹치는 영역도 번갈아 살펴 중앙 근처의 두 사람을 놓치지 않게 한다.
    for (const x of inner ? [0.34, 0.66] : [0.25, 0.75]) {
      const p = await predict({ ...original, x: w * x, width: w * (inner ? 0.45 : 0.54) });
      const fixed = [5, 6, 11, 12, 13, 14, 15, 16];
      const center = (p[11][0] + p[12][0]) / 2;
      if (
        !fixed.every((i) => visible(p[i]) && p[i][2] >= 0.48) ||
        Math.abs(center - x) > 0.15 ||
        p[11][1] - p[5][1] < 0.08 ||
        p[15][1] - p[11][1] < 0.1
      )
        return false;
      centers.push({ hip: center, shoulder: (p[5][0] + p[6][0]) / 2 });
    }
    const gap = centers[1].hip - centers[0].hip;
    return inner ? gap > 0.2 && centers[1].shoulder - centers[0].shoulder > 0.16 : gap > 0.26;
  };
  // 정지 사진은 시간축 정보가 없다. 좌우 반전본을 한 번 더 보고 같은 위치를 찾는지 확인한다.
  track.photo = async () => {
    const first = await infer(0, original);
    if (!first.points) return null;
    const region = follow(first);
    // 정지 사진에서만 확대율을 바꿔 입력 격자의 위치에 따른 관절 오차를 줄인다.
    const pair = async (area) => [await predict(area), await predict(area, true)];
    return {
      initial: await pair(region),
      zoom: (scale) => pair({ ...region, width: region.width * scale, height: region.height * scale }),
    };
  };
  // 실시간 촬영은 확대 영역을 매번 바꾸면 정지한 사람도 움직이는 것처럼 보인다.
  track.fullFrame = () => predict(original);
  return track;
}
