import { advice, findIntervals } from './intervals.js';
import { timeText } from './player.js';

const el = (id) => document.getElementById(id);
const titles = { knees: '무릎 모임 의심', balance: '좌우 불균형 의심' };

function describe({ mode, value }) {
  const amount = Math.round(Math.abs(value));
  if (mode === 'knees') return '발목 대비 무릎 간격 ' + amount + '% 좁아짐';
  return '발목선 보정 후 골반 기울기 ' + amount + '° 변화 · 화면 ' + (value > 0 ? '오른쪽' : '왼쪽') + ' 높음';
}

export function createFlags(jump) {
  let rows = [];
  function setData(samples, references, scenes, aspect) {
    rows = [];
    for (const id of ['bands', 'flagList', 'flagNote', 'flagCount', 'activeFlag'])
      el(id).replaceChildren();
    el('activeFlag').hidden = true;
    el('reasonList').replaceChildren();
    el('reasonBox').hidden = true;
    el('flags').hidden = !samples.length;
    const result = findIntervals(samples, references, scenes, aspect);
    if (!samples.length) return result;
    const { reviewed, intervals, decisions } = result;
    const skipped = decisions.filter((d) => d.issue);
    const reason = advice[skipped[0]?.issue] ?? advice.standing;
    if (skipped.length) {
      for (const { t, issue } of skipped) {
        const row = document.createElement('button');
        row.type = 'button';
        row.dataset.reason = issue;
        row.textContent = timeText(t) + ' · ' + advice[issue];
        row.onclick = () => jump('angles', t);
        el('reasonList').append(row);
      }
      el('reasonBox').hidden = false;
    }
    const duration = el('video').duration;
    el('flagCount').textContent = reviewed ? intervals.length + '곳' : '판단 보류';
    if (!reviewed) {
      el('flagNote').textContent = reason;
      return result;
    }
    el('flagNote').textContent =
      '최저점 ' +
      reviewed +
      '개 확인' +
      (skipped.length ? ' · ' + skipped.length + '개 판단 보류' : '') +
      (intervals.length
        ? ' · 누르면 변화가 가장 큰 순간에 멈춰요.'
        : ' · 확인한 장면에서 지속적인 변화가 감지되지 않았어요.') +
      (skipped.length ? ' ' + reason : '');
    for (const interval of intervals) {
      const { mode, start, end, peak } = interval;
      const band = document.createElement('i');
      band.className = mode;
      band.style.left = (start / duration) * 100 + '%';
      band.style.width = ((end - start) / duration) * 100 + '%';
      el('bands').append(band);

      const button = document.createElement('button');
      button.type = 'button';
      button.className = mode;
      const title = document.createElement('strong'),
        range = document.createElement('span'),
        detail = document.createElement('small');
      title.textContent = titles[mode];
      range.textContent = timeText(start) + ' – ' + timeText(end);
      detail.textContent = describe(interval);
      button.append(title, range, detail);
      button.onclick = () => jump(mode, peak);
      el('flagList').append(button);
      rows.push({ button, interval, active: false });
    }
    return result;
  }
  function update(t) {
    // 재생 중에는 경계를 지날 때만 화면을 갱신한다. 겹친 두 표시도 함께 읽을 수 있다.
    let changed = false;
    for (const row of rows) {
      const active = t >= row.interval.start && t <= row.interval.end;
      if (row.active === active) continue;
      changed = true;
      row.active = active;
      row.button.setAttribute('aria-current', String(active));
    }
    if (!changed) return;
    const names = rows.filter((r) => r.active).map((r) => titles[r.interval.mode]);
    el('activeFlag').textContent = names.join(' · ');
    el('activeFlag').hidden = !names.length;
  }
  return { setData, update };
}
