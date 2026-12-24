// 측정선은 원본 비율을 보존하고 글씨는 화면 너비를 기준으로 그린다.
// 휴대폰에서 세로 영상 양옆의 여백까지 써서 무릎을 숫자로 덮지 않게 한다.
const lime = '#c6ff00';
const ice = '#80e2ff';
const white = '#fff';
const clamp = (n, low, high) => Math.min(high, Math.max(low, n));

export function drawGuides(ctx, points, guide, width, height, aspect, unit = 1) {
  if (!guide?.form || !points) return;
  const { mode, form } = guide;
  const w = Math.min(width, height * aspect),
    h = w / aspect;
  const pixel = ([x, y]) => [(width - w) / 2 + x * w, (height - h) / 2 + y * h];
  const line = (a, b, color, dashed = false) => {
    ctx.beginPath();
    ctx.moveTo(...a);
    ctx.lineTo(...b);
    ctx.setLineDash(dashed ? [4 * unit, 3 * unit] : []);
    ctx.strokeStyle = '#121417aa';
    ctx.lineWidth = 4 * unit;
    ctx.stroke();
    ctx.strokeStyle = color;
    ctx.lineWidth = 2 * unit;
    ctx.stroke();
    ctx.setLineDash([]);
  };
  // 표시는 화면 좌우에 나눠 두되 좌우 표기는 사람 기준을 유지한다.
  function badge(point, label, color, onRight, shift = 0) {
    const bw = ctx.measureText(label).width + 14 * unit;
    const x = onRight ? width - bw - 9 * unit : 9 * unit;
    const y = clamp(point[1] + shift * unit, 18 * unit, height - 18 * unit);
    const near = [onRight ? x : x + bw, y];
    line(point, near, color);
    ctx.beginPath();
    ctx.roundRect(x, y - 13 * unit, bw, 26 * unit, 8 * unit);
    ctx.fillStyle = '#101216f2';
    ctx.fill();
    ctx.fillStyle = color;
    ctx.fillText(label, x + bw / 2, y + 0.5 * unit);
  }
  const degree = (value) => Math.round(Math.abs(value)) + '°';
  ctx.save();
  ctx.lineCap = 'round';
  ctx.font = 'bold ' + 14 * unit + 'px Pretendard, sans-serif';
  ctx.textBaseline = 'middle';
  ctx.textAlign = 'center';
  if (mode === 'torso' && form.torso !== null) {
    const hip = pixel(form.center.hip),
      shoulder = pixel(form.center.shoulder);
    line(hip, [hip[0], shoulder[1] - 12 * unit], white, true);
    line(hip, shoulder, ice);
    badge(shoulder, degree(form.torso), ice, shoulder[0] >= hip[0], -12);
  }
  if (mode === 'balance') {
    for (const [i, value, title, color, shift] of [
      [5, form.shoulders, '어깨', ice, -9],
      [11, form.pelvis, '골반', lime, 9],
    ]) {
      if (value === null) continue;
      const a = pixel(points[i]),
        b = pixel(points[i + 1]);
      const y = (a[1] + b[1]) / 2;
      line(
        [Math.min(a[0], b[0]) - 16 * unit, y],
        [Math.max(a[0], b[0]) + 16 * unit, y],
        white,
        true,
      );
      line(a, b, color);
      const edge = i === 5 ? (a[0] < b[0] ? a : b) : a[0] > b[0] ? a : b;
      badge(edge, title + ' ' + degree(value), color, i === 11, shift);
    }
  }
  if (mode === 'angles' || mode === 'knees') {
    for (const [i, side, title, color] of [
      [13, form.left, '좌', lime],
      [14, form.right, '우', ice],
    ]) {
      if (side.knee === null) continue;
      const knee = pixel(points[i]);
      const right =
        points[13] && points[14]
          ? (i === 13) === points[13][0] >= points[14][0]
          : knee[0] > width / 2;
      if (mode === 'angles') {
        const hip = pixel(points[i - 2]),
          ankle = pixel(points[i + 2]);
        const angle = ([x, y]) => Math.atan2(y - knee[1], x - knee[0]);
        const start = angle(hip),
          end = angle(ankle);
        const radius = Math.min(15 * unit, Math.hypot(hip[0] - knee[0], hip[1] - knee[1]) * 0.6);
        ctx.beginPath();
        ctx.arc(...knee, radius, start, end, Math.sin(end - start) < 0);
        ctx.strokeStyle = '#14171ad9';
        ctx.lineWidth = 5 * unit;
        ctx.stroke();
        ctx.strokeStyle = color;
        ctx.lineWidth = 2.5 * unit;
        ctx.stroke();
        badge(knee, title + ' ' + degree(side.knee), color, right, 10);
      } else if (side.travel !== null) {
        const start = pixel([side.startX, points[i][1]]);
        line([start[0], start[1] - 18 * unit], [start[0], start[1] + 18 * unit], white, true);
        line(start, knee, color);
        const amount = Math.round(Math.abs(side.travel));
        badge(
          knee,
          title + ' ' + (amount ? (side.travel > 0 ? '→' : '←') : '') + amount + '%',
          color,
          right,
          16,
        );
      }
    }
  }
  ctx.restore();
}

export function displayGuides(canvas, video, points, guide) {
  const w = canvas.clientWidth,
    h = canvas.clientHeight;
  // 큰 휴대폰 화면에서도 안내선 레이어만 위해 3배 이상의 메모리를 쓰지 않는다.
  const scale = Math.min(2, window.devicePixelRatio || 1);
  const width = Math.round(w * scale),
    height = Math.round(h * scale);
  if (width !== canvas.width || height !== canvas.height) {
    canvas.width = width;
    canvas.height = height;
  }
  const ctx = canvas.getContext('2d');
  ctx.setTransform(scale, 0, 0, scale, 0, 0);
  ctx.clearRect(0, 0, w, h);
  drawGuides(
    ctx,
    points,
    guide,
    w,
    h,
    video.videoWidth / video.videoHeight,
    Math.min(1.2, w / 310, h / 240),
  );
}
