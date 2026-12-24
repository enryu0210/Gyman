import { emptyLabels, complete, addRange, compareLabels } from './scoring.js';
import { renderComparison } from './comparison.js';
import { timeText } from './player.js';
import { createLandmarks } from './landmarks.js';

const el = (id) => document.getElementById(id);
const tabs = [...document.querySelectorAll('[data-label]')];

export function createCoach({ jump, pauseAt, submit }) {
  let labels, mode, start, duration, report, practice;
  const landmarks = createLandmarks(() => render());
  const canSubmit = () => start === null && !landmarks.pending() && complete(labels);
  const ranges = () => (mode === 'excluded' ? labels.excluded : labels[mode].ranges);
  function reset() {
    landmarks.reset();
    labels = emptyLabels();
    mode = 'knees';
    start = null;
    report = null;
    duration = 0;
    practice = false;
    el('coach').hidden = true;
    el('comparison').hidden = true;
    el('comparison').querySelector('details').open = false;
    el('coverage').textContent = '';
    el('markMessage').textContent = '';
    el('labelEditor').hidden = false;
    el('scoreRows').replaceChildren();
    el('markedRanges').replaceChildren();
    el('saveLabels').textContent = '기록 저장';
    el('saveHelp').textContent =
      '영상이나 모드를 바꾸면 기록이 사라져요. 저장 파일에는 구간·판정·각도만 담아요. 영상과 파일 이름, 관절 좌표는 담지 않아요.';
  }
  function render(message) {
    const excluded = mode === 'excluded';
    const pending = start !== null;
    const marked = ranges();
    const count = Object.values(labels).filter((l) => l.status && l.status !== 'pending').length;
    el('labelCount').textContent = (practice ? '예시 연습 · ' : '') + count + ' / 2';
    for (const tab of tabs) {
      const key = tab.dataset.label;
      tab.disabled = pending;
      tab.setAttribute('aria-pressed', String(key === mode));
      tab.classList.toggle(
        'done',
        key === 'excluded' ? labels.excluded.length > 0 : labels[key].status !== 'pending',
      );
    }
    el('beginMark').textContent = pending ? '시작 취소' : '시작';
    el('finishMark').disabled = !pending;
    el('wholeChoices').hidden = excluded || pending || marked.length > 0;
    el('noMark').setAttribute('aria-pressed', String(labels[mode]?.status === 'none'));
    el('unknownMark').setAttribute('aria-pressed', String(labels[mode]?.status === 'unknown'));
    el('evaluate').disabled = el('saveLabels').disabled = !canSubmit();
    el('freeze').disabled = pending;
    el('beginMark').disabled = landmarks.pending();
    el('markMessage').textContent =
      message ??
      (landmarks.pending()
        ? '각도 표시를 마치거나 지워 주세요.'
        : pending
          ? timeText(start) + '부터 · 더 늦은 시점에서 끝을 눌러 주세요.'
          : excluded
            ? '가리거나 잘린 시간을 표시하면 두 항목에서 모두 제외해요.'
            : complete(labels)
              ? '확정 뒤에는 수정할 수 없어요.'
              : '두 항목을 모두 확인해 주세요.');
    el('markedRanges').replaceChildren();
    marked.forEach(({ start: from, end }, i) => {
      const line = document.createElement('div');
      const show = document.createElement('button'),
        remove = document.createElement('button');
      show.textContent = timeText(from) + ' – ' + timeText(end);
      show.onclick = () => jump(from);
      remove.textContent = '삭제';
      remove.disabled = pending;
      remove.setAttribute('aria-label', timeText(from) + ' 구간 삭제');
      remove.onclick = () => {
        marked.splice(i, 1);
        if (!excluded && !marked.length) labels[mode].status = 'pending';
        render();
      };
      line.append(show, remove);
      el('markedRanges').append(line);
    });
  }
  for (const tab of tabs)
    tab.onclick = () => {
      mode = tab.dataset.label;
      render();
    };
  for (const [id, status] of [
    ['noMark', 'none'],
    ['unknownMark', 'unknown'],
  ]) {
    el(id).onclick = () => {
      const label = labels[mode];
      label.status = label.status === status ? 'pending' : status;
      render();
    };
  }
  el('beginMark').onclick = () => {
    start = start === null ? pauseAt() : null;
    render();
  };
  el('finishMark').onclick = () => {
    if (start === null) return;
    try {
      addRange(labels, mode, start, pauseAt(), duration);
      start = null;
      render();
    } catch (e) {
      render(e.message);
    }
  };
  el('evaluate').onclick = () => {
    if (!canSubmit()) return;
    el('coach').hidden = true;
    submit();
  };
  // 판정 전 원본과 판정 후의 결과를 구분한다. 기기 안에서만 내려받고 파일 이름에 회원 정보를 넣지 않는다.
  el('saveLabels').onclick = () => {
    if (!canSubmit()) return;
    try {
      const data = {
        practice,
        ...(report ?? { version: 1, duration, labels, knee: landmarks.reading() }),
      };
      const link = document.createElement('a');
      link.href = URL.createObjectURL(
        new Blob([JSON.stringify(data, null, 2)], { type: 'application/json' }),
      );
      link.download = report ? 'Gyman-comparison.json' : 'Gyman-labels.json';
      link.click();
      setTimeout(() => URL.revokeObjectURL(link.href), 1000);
    } catch {
      el('saveHelp').textContent = '저장할 수 없어요. 브라우저의 다운로드 설정을 확인해 주세요.';
    }
  };
  function edit(seconds, isDemo) {
    duration = seconds;
    practice = isDemo;
    el('coach').hidden = false;
    render();
  }
  function compare(result, reference) {
    report = compareLabels(labels, result, duration);
    report.knee = landmarks.compare(reference);
    el('labelEditor').hidden = true;
    el('comparison').hidden = false;
    el('coach').hidden = false;
    el('saveLabels').textContent = '판정과 비교 결과 저장';
    renderComparison(report, jump, practice);
  }
  reset();
  return { reset, edit, compare, referenceTime: () => landmarks.reading()?.time };
}
