import { jointAngle } from './motion.js';
import { timeText } from './player.js';

const el = (id) => document.getElementById(id);
const rounded = (value) => Math.round(value * 10) / 10;

// 같은 시각을 두 번 탐색하면 브라우저에 따라 이웃 프레임을 읽을 수 있어 정지 화면을 공유한다.
// 두 번째 사람이 짚는 동안에는 첫 사람의 표시와 계산값을 모두 숨긴다.
export function createLandmarks(onChange) {
  const video = el('video'),
    canvas = el('still'),
    frame = document.createElement('canvas');
  const hint = el('landmarkHint');
  let selection = null,
    points = [];
  const pending = () => !!selection && selection.angles.length < 2;
  function paint() {
    const ctx = canvas.getContext('2d');
    const scale = Math.max(1, canvas.width / 360);
    // 투명한 프레임에서도 앞사람이 찍은 점이 다음 화면에 남지 않게 한다.
    ctx.clearRect(0, 0, canvas.width, canvas.height);
    ctx.drawImage(frame, 0, 0);
    ctx.strokeStyle = '#17181b';
    ctx.fillStyle = '#ceff00';
    ctx.lineWidth = 1.5 * scale;
    for (const [x, y] of points) {
      ctx.beginPath();
      ctx.arc(x * canvas.width, y * canvas.height, 4 * scale, 0, 2 * Math.PI);
      ctx.fill();
      ctx.stroke();
    }
  }
  function draw() {
    el('pickFrame').hidden = !!selection;
    el('dropFrame').hidden = !selection;
    canvas.hidden = el('pointActions').hidden = !pending();
    el('undoPoint').disabled = !points.length;
    el('confirmPoints').disabled = points.length !== 3;
    if (!selection) {
      hint.textContent = '';
      return;
    }
    const { time, angles, leg } = selection;
    const info = timeText(time) + ' · ' + (leg === 'left' ? '왼쪽' : '오른쪽') + ' · ';
    if (!pending()) {
      hint.textContent = info + '두 사람 모두 표시했어요.';
      return;
    }
    el('confirmPoints').textContent = angles.length ? '두 번째 확정' : '첫 표시 확정';
    const next = ['고관절', '무릎', '발목'][points.length];
    hint.textContent =
      info +
      (angles.length ? '두 번째 사람' : '첫 번째 사람') +
      ' · ' +
      (next ? next + ' 중심을 짚어 주세요.' : '위치를 확인해 주세요.');
    paint();
  }
  function clearBitmaps() {
    // 확정하거나 영상을 바꾸면 두 장의 임시 프레임과 원본 위치를 즉시 버린다.
    frame.width = canvas.width = 1;
    points = [];
  }
  function reset() {
    clearBitmaps();
    selection = null;
    el('landmarks').open = false;
    el('legName').value = '';
    el('viewName').value = 'side';
    el('angleResult').hidden = true;
    el('angleResult').textContent = '';
    draw();
  }
  el('freeze').onclick = () => {
    const leg = el('legName').value;
    if (!leg) {
      hint.textContent = '표시할 다리를 선택해 주세요.';
      return;
    }
    video.pause();
    if (video.seeking || video.readyState < 2) {
      hint.textContent = '장면이 보일 때 다시 눌러 주세요.';
      return;
    }
    try {
      const scale = Math.min(1, 1280 / Math.max(video.videoWidth, video.videoHeight));
      canvas.width = frame.width = Math.round(video.videoWidth * scale);
      canvas.height = frame.height = Math.round(video.videoHeight * scale);
      frame.getContext('2d').drawImage(video, 0, 0, frame.width, frame.height);
      selection = { leg, view: el('viewName').value, time: video.currentTime, angles: [] };
      draw();
    } catch {
      reset();
      el('landmarks').open = true;
      hint.textContent = '정지 화면을 만들 수 없어요. 동영상을 다시 확인해 주세요.';
    }
    onChange();
  };
  canvas.onclick = (event) => {
    if (!pending() || points.length === 3) return;
    const box = canvas.getBoundingClientRect();
    points.push([
      (event.clientX - box.left) / box.width,
      (event.clientY - box.top) / box.height,
      1,
    ]);
    draw();
  };
  el('undoPoint').onclick = () => {
    points.pop();
    draw();
  };
  el('dropFrame').onclick = () => {
    reset();
    onChange();
  };
  el('confirmPoints').onclick = () => {
    if (!pending() || points.length !== 3) return;
    const angle = jointAngle(...points, canvas.width / canvas.height);
    if (angle == null) {
      hint.textContent = '점이 너무 가까워요. 한 점씩 취소해 다시 짚어 주세요.';
      return;
    }
    selection.angles.push(rounded(angle));
    points = [];
    if (!pending()) clearBitmaps();
    draw();
    onChange();
  };
  function compare(sample) {
    if (!selection || pending()) return;
    const [first, second] = selection.angles;
    const i = selection.leg === 'left' ? 11 : 12,
      p = sample?.points;
    const value = p
      ? jointAngle(p[i], p[i + 2], p[i + 4], video.videoWidth / video.videoHeight)
      : null;
    const ai = value == null ? null : rounded(value);
    const difference = rounded(Math.abs(first - second));
    const gaps = ai == null ? null : selection.angles.map((a) => rounded(Math.abs(a - ai)));
    el('angleResult').hidden = false;
    el('angleResult').textContent =
      timeText(selection.time) +
      ' · ' +
      (selection.leg === 'left' ? '왼쪽' : '오른쪽') +
      ' 무릎\n' +
      '두 사람 ' +
      first +
      '°와 ' +
      second +
      '° · 차이 ' +
      difference +
      '°\n' +
      (ai == null
        ? 'AI가 이 다리를 읽지 못해 비교를 보류했어요.'
        : 'AI ' + ai + '° · 각각 ' + gaps[0] + '°, ' + gaps[1] + '° 차이');
    return { ...selection, difference, ai, gaps };
  }
  return { reset, pending, compare, reading: () => selection };
}
