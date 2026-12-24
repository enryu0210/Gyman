import { measureForm } from './measurements.js';

const el = (id) => document.getElementById(id);
const lime = '#c6ff00',
  ice = '#80e2ff';
const modes = {
  angles: {
    title: '무릎 각도',
    keys: ['왼쪽', '오른쪽'],
    colors: [lime, ice],
    values: (f) => [f.left.knee, f.right.knee],
  },
  knees: {
    title: '무릎 이동',
    keys: ['왼쪽', '오른쪽'],
    colors: [lime, ice],
    sign: '+ 오른쪽 이동',
    values: (f) => [f.left.travel, f.right.travel],
  },
  torso: {
    title: '상체 기울기',
    keys: ['수직선과의 각도'],
    colors: [ice],
    values: (f) => [f.torso === null ? null : Math.abs(f.torso)],
  },
  balance: {
    title: '좌우 균형',
    keys: ['어깨', '골반'],
    colors: [ice, lime],
    sign: '+ 오른쪽이 높음',
    values: (f) => [f.shoulders, f.pelvis],
  },
};

let trend = null;

// 재생할 때마다 모든 관절 각도를 다시 구하지 않고 항목을 바꿀 때만 좌표를 계산한다.
export function setTrend(mode, samples, references, aspect, height) {
  const spec = modes[mode];
  const title = height ? '골반 높이' : spec.title;
  el('chartTitle').textContent = title;
  el('chart').setAttribute('aria-label', '시간별 ' + title + ' 및 최저점');
  el('graphTime').setAttribute('aria-label', title + ' 그래프에서 시점 이동');
  el('switchChart').hidden = el('inspector').hidden;
  el('switchChart').textContent = height ? spec.title : '골반 높이';
  el('chartKey').hidden = height;
  trend = null;
  if (height) return;
  el('keyA').textContent = spec.keys[0];
  el('keyB').hidden = !spec.keys[1];
  el('keyB').textContent = spec.keys[1] ?? '';
  el('keyA').style.setProperty('--key', spec.colors[0]);
  el('keyB').style.setProperty('--key', spec.colors[1] ?? ice);

  const unit = mode === 'knees' ? '%' : '°';
  let range = 0;
  const rows = samples.map(({ t, points }, i) => {
    const form = measureForm(points, aspect, references[i]);
    const values = form ? spec.values(form) : [];
    for (const n of values) if (n !== null) range = Math.max(range, Math.abs(n));
    return { t, values };
  });
  const max = mode === 'angles' ? 180 : Math.max(5, Math.ceil(range / 5) * 5);
  const min = spec.sign ? -max : 0;
  el('scale').textContent = spec.sign ?? '0 – ' + max + unit;
  trend = { rows, min, max, spec, unit };
}

function paths(rows, count, x, y) {
  return Array.from({ length: count }, (_, i) => {
    const line = new Path2D();
    let previous = -Infinity;
    for (const row of rows) {
      const value = row.values[i];
      if (value == null) {
        previous = -Infinity;
        continue;
      }
      // 가려진 구간 앞뒤의 수치를 직선으로 잇지 않는다.
      if (row.t - previous > 0.25) line.moveTo(x(row.t), y(value));
      else line.lineTo(x(row.t), y(value));
      previous = row.t;
    }
    return line;
  });
}

export function drawTrend(ctx, w, h, scenes, t, duration) {
  if (!trend) return false;
  const { rows, min, max, spec, unit } = trend;
  const x = (time) => (w * time) / duration;
  const y = (value) => 10 + ((h - 20) * (max - value)) / (max - min);
  if (trend.w !== w || trend.h !== h) {
    trend.lines = paths(rows, spec.colors.length, x, y);
    trend.w = w;
    trend.h = h;
  }
  ctx.lineWidth = 1;
  ctx.strokeStyle = '#ffffff35';
  ctx.beginPath();
  for (const scene of scenes) {
    ctx.moveTo(x(scene.t), 6);
    ctx.lineTo(x(scene.t), h - 6);
  }
  ctx.stroke();
  ctx.lineWidth = 2;
  ctx.lineJoin = 'round';
  for (const [i, path] of trend.lines.entries()) {
    ctx.strokeStyle = spec.colors[i];
    ctx.stroke(path);
  }
  ctx.fillStyle = '#fff';
  ctx.fillRect(x(t) - 0.75, 0, 1.5, h);
  if (spec.sign) {
    ctx.font = '12px Pretendard, sans-serif';
    for (const n of [max, min]) {
      const label = (n > 0 ? '+' : '') + n + unit;
      ctx.fillStyle = '#16181de6';
      ctx.fillRect(0, y(n) - 9, ctx.measureText(label).width + 6, 18);
      ctx.fillStyle = '#c8cbd1';
      ctx.fillText(label, 1, y(n) + 4);
    }
  }
  return true;
}
