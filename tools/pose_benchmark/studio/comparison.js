import { categories } from './scoring.js';
import { timeText } from './player.js';

const el = (id) => document.getElementById(id);
const pct = (value) => (value == null ? '—' : Math.round(value * 100) + '%');

function textRow(parent, tag, value) {
  const row = document.createElement(tag);
  row.textContent = value;
  parent.append(row);
  return row;
}

export function renderComparison(report, jump, practice) {
  el('scoreRows').replaceChildren();
  el('coverage').textContent =
    (practice ? '예시 연습 · ' : '') +
    'AI 비교 가능 ' +
    report.reviewed +
    '개 · 판단 보류 ' +
    report.withheld.length +
    '개' +
    (report.reviewed ? '' : ' · 비교할 최저점이 없어 자동 판정 성능을 확인할 수 없어요.');
  for (const [mode, title] of Object.entries(categories)) {
    const score = report.scores[mode];
    const row = document.createElement('section');
    el('scoreRows').append(row);
    textRow(row, 'h3', title);
    if (!score) {
      textRow(row, 'p', '트레이너가 판단 불가로 선택해 제외했어요.');
      continue;
    }
    const missed = score.misses.length;
    const unobserved = score.misses.filter((m) => m.unobserved).length;
    textRow(
      row,
      'strong',
      '일치 ' + score.hits + ' · 놓침 ' + missed + ' · 추가 ' + score.extras.length,
    );
    textRow(
      row,
      'p',
      '검출률 ' +
        pct(score.recall) +
        ' · 정밀도 ' +
        pct(score.precision) +
        ' · 시간 겹침률 ' +
        pct(score.timeIoU),
    );
    if (unobserved) textRow(row, 'p', '놓친 구간 중 ' + unobserved + '곳은 AI 관측 범위 밖이에요.');
    if (score.ignored)
      textRow(row, 'p', '제외한 시간의 자동 표시 ' + score.ignored + '곳은 집계에서 뺐어요.');
    const listed = [
      ...score.matches.map((m) => ({ title: '일치 ' + pct(m.ratio), range: m.label })),
      ...score.misses.map((m) => ({ title: '트레이너만', range: m.label })),
      ...score.extras.map((range) => ({ title: 'AI만', range })),
    ];
    for (const item of listed.sort((a, b) => a.range.start - b.range.start)) {
      const { start, end } = item.range;
      const button = textRow(
        row,
        'button',
        item.title + '   ' + timeText(start) + ' – ' + timeText(end),
      );
      button.onclick = () => {
        document.querySelector('[data-mode="' + mode + '"]').click();
        jump(start);
        el('player').scrollIntoView({ block: 'start' });
      };
    }
  }
}
