import { visible } from './motion.js';
import { drawTrend } from './trends.js';

const byId = (id) => document.getElementById(id);
const links = [
  [5, 6],
  [5, 7],
  [7, 9],
  [6, 8],
  [8, 10],
  [5, 11],
  [6, 12],
  [11, 12],
  [11, 13],
  [13, 15],
  [12, 14],
  [14, 16],
];
const volt = '#c6ff00';

export function timeText(seconds, precise = true) {
  const cs = Math.round(Math.max(0, seconds) * 100);
  const pad = (value) => String(value).padStart(2, '0');
  return (
    pad(Math.floor(cs / 6000)) +
    ':' +
    pad(Math.floor(cs / 100) % 60) +
    (precise ? '.' + pad(cs % 100) : '')
  );
}

// 12개 몸 관절만 표시한다. 얼굴은 표시 대상에서 제외하고, 신뢰도가 낮은 선은 끊는다.
export function drawPose(ctx, points) {
  if (!points) return;
  const { width, height } = ctx.canvas;
  const unit = Math.max(0.7, Math.min(width / 350, height / 560));
  ctx.lineCap = 'round';
  ctx.lineJoin = 'round';
  ctx.beginPath();
  for (const [a, b] of links) {
    const from = points[a],
      to = points[b];
    if (!visible(from) || !visible(to)) continue;
    ctx.moveTo(from[0] * width, from[1] * height);
    ctx.lineTo(to[0] * width, to[1] * height);
  }
  // 밝은 벽이나 옷과 겹칠 때도 선과 관절 중심을 읽을 수 있어야 한다.
  ctx.strokeStyle = 'rgba(10,15,8,.78)';
  ctx.lineWidth = 5 * unit;
  ctx.stroke();
  ctx.lineWidth = 2.7 * unit;
  ctx.strokeStyle = volt;
  ctx.stroke();
  for (const p of points.slice(5)) {
    if (!visible(p)) continue;
    ctx.beginPath();
    ctx.arc(p[0] * width, p[1] * height, 4.4 * unit, 0, Math.PI * 2);
    ctx.fillStyle = '#fff';
    ctx.fill();
    ctx.strokeStyle = '#17191b';
    ctx.lineWidth = 1.7 * unit;
    ctx.stroke();
  }
}

export function renderFrame(canvas, video, points, maxDimension = Infinity) {
  const scale = Math.min(1, maxDimension / Math.max(video.videoWidth, video.videoHeight));
  const w = Math.round(video.videoWidth * scale),
    h = Math.round(video.videoHeight * scale);
  if (canvas.width !== w || canvas.height !== h) {
    canvas.width = w;
    canvas.height = h;
  }
  const ctx = canvas.getContext('2d');
  ctx.drawImage(video, 0, 0, w, h);
  drawPose(ctx, points);
}

export function thumbnail(canvas, video, points) {
  // 목록에서는 골반을 중심에 두고 동작을 크게 보여 준다. 저장할 때는 영상 전체를 쓴다.
  const { videoWidth: w, videoHeight: h } = video;
  const ctx = canvas.getContext('2d');
  const targetHeight = canvas.height;
  const ys = points
    .slice(5)
    .filter(visible)
    .map((p) => p[1]);
  const y = (Math.max(...ys) + Math.min(...ys)) / 2 - 0.035;
  const x = (points[11][0] + points[12][0]) / 2;
  const factor = targetHeight / (Math.min(1, (Math.max(...ys) - Math.min(...ys)) * 1.62) * h);
  ctx.fillStyle = '#101215';
  ctx.fillRect(0, 0, canvas.width, targetHeight);
  const width = w * factor;
  const left =
    width < canvas.width
      ? (canvas.width - width) / 2
      : Math.min(0, Math.max(canvas.width - width, canvas.width / 2 - x * width));
  ctx.drawImage(
    video,
    left,
    Math.min(0, Math.max(targetHeight - h * factor, targetHeight / 2 - y * h * factor)),
    width,
    h * factor,
  );
}

export function showMarkerTimes(scenes, duration) {
  const marks = byId('marks');
  marks.replaceChildren();
  for (const scene of scenes) {
    const tick = document.createElement('i');
    tick.style.left = (scene.t * 100) / duration + '%';
    marks.append(tick);
  }
}

export function drawChart(frames, scenes, t, duration) {
  const chart = byId('chart');
  const w = chart.clientWidth,
    h = chart.clientHeight;
  const scale = Math.min(2, window.devicePixelRatio || 1);
  if (chart.width !== Math.round(w * scale) || chart.height !== Math.round(h * scale)) {
    chart.width = Math.round(w * scale);
    chart.height = Math.round(h * scale);
  }
  const ctx = chart.getContext('2d');
  ctx.setTransform(scale, 0, 0, scale, 0, 0);
  ctx.clearRect(0, 0, w, h);
  ctx.strokeStyle = '#36393f';
  ctx.lineWidth = 1;
  ctx.beginPath();
  for (const y of [10, h / 2, h - 10]) {
    ctx.moveTo(0, y);
    ctx.lineTo(w, y);
  }
  ctx.stroke();
  if (drawTrend(ctx, w, h, scenes, t, duration)) return;
  const values = frames.filter((f) => f.hip != null).map((f) => f.hip);
  if (!values.length) return;
  const low = Math.min(...values);
  const spread = Math.max(0.09, Math.max(...values) - low);
  const x = (time) => (w * time) / duration;
  const y = (pose) => 10 + ((h - 20) * (pose.hip - low)) / spread;
  const line = new Path2D();
  let gap = true;
  for (const f of frames) {
    if (f.hip == null) {
      gap = true;
      continue;
    }
    if (gap) line.moveTo(x(f.t), y(f));
    else line.lineTo(x(f.t), y(f));
    gap = false;
  }
  ctx.strokeStyle = volt;
  ctx.lineWidth = 2.3;
  ctx.lineJoin = 'round';
  ctx.stroke(line);
  ctx.beginPath();
  ctx.moveTo(x(t), 0);
  ctx.lineTo(x(t), h);
  ctx.lineWidth = 1.5;
  ctx.strokeStyle = '#fff9';
  ctx.stroke();
  for (const f of scenes) {
    ctx.beginPath();
    ctx.arc(x(f.t), y(f), 5, 0, 2 * Math.PI);
    ctx.strokeStyle = '#16181d';
    ctx.lineWidth = 2;
    ctx.fillStyle = Math.abs(f.t - t) < 0.05 ? 'white' : volt;
    ctx.fill();
    ctx.stroke();
  }
}

export function showFrame(
  video,
  points,
  frames,
  scenes,
  ready,
  t = video.currentTime,
  blind = false,
) {
  if (video.readyState < 2) return;
  const duration = video.duration;
  byId('ambient').getContext('2d').drawImage(video, 0, 0, 64, 64);
  const overlay = !blind && byId('overlay').checked;
  renderFrame(
    byId('screen'),
    video,
    overlay ? points : null,
    ready ? Math.max(1280, byId('stage').clientWidth) : 640,
  );
  byId('weak').hidden = !ready || !!points || !overlay;
  for (const id of ['scrub', 'graphTime']) {
    const slider = byId(id);
    slider.value = t;
    slider.setAttribute('aria-valuetext', timeText(t));
  }
  byId('scrub').style.setProperty('--played', (100 * t) / duration + '%');
  byId('now').textContent = timeText(t);
  byId('current').textContent = timeText(t);
  if (blind) return;
  drawChart(frames, scenes, t, duration);
  const marks = byId('marks').children;
  byId('list')
    .querySelectorAll('.jump')
    .forEach((button, i) => {
      const active = Math.abs(scenes[i].t - t) < 0.05;
      button.setAttribute('aria-pressed', String(active));
      marks[i]?.classList.toggle('active', active);
    });
}
