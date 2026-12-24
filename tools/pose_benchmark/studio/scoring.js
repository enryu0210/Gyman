// 한 사람이 본 원본 구간과 자동 표시가 차지하는 시간을 비교한다.
// 겹쳐 있는 두 지표는 서로 다른 현상이므로 각각 따로 집계한다.
export const categories = { knees: '무릎 모임', balance: '좌우 불균형' };

export function emptyLabels() {
  return {
    knees: { status: 'pending', ranges: [] },
    balance: { status: 'pending', ranges: [] },
    excluded: [],
  };
}

const overlap = (a, b) => Math.max(0, Math.min(a.end, b.end) - Math.max(a.start, b.start));
const length = (r) => r.end - r.start;
const intersects = (range, list) => list.some((other) => overlap(range, other) > 0);
const total = (ranges) => ranges.reduce((sum, r) => sum + length(r), 0);

export function addRange(labels, mode, start, end, duration) {
  if (![start, end, duration].every(Number.isFinite) || start < 0 || end > duration || end <= start)
    throw Error('시작보다 뒤로 이동한 다음 끝을 눌러 주세요.');
  const exclude = mode === 'excluded';
  const ranges = exclude ? labels.excluded : labels[mode].ranges;
  if (intersects({ start, end }, ranges)) throw Error('같은 항목에 이미 표시한 시간이 있어요.');
  if (exclude && total(ranges) + end - start >= duration - 1e-6)
    throw Error('영상 전체를 볼 수 없다면 두 항목에서 판단 불가를 선택해 주세요.');
  // 판단할 수 없는 부분을 두 지표 모두에서 빼므로 기존 판정과 모순되는 입력을 막는다.
  const conflict = exclude
    ? Object.keys(categories).flatMap((key) => labels[key].ranges)
    : labels.excluded;
  if (intersects({ start, end }, conflict))
    throw Error('판단 불가 구간과 표시 구간이 겹쳐요. 기존 구간을 확인해 주세요.');
  ranges.push({ start, end });
  ranges.sort((a, b) => a.start - b.start);
  if (!exclude) labels[mode].status = 'marked';
}

export function complete(labels) {
  return Object.keys(categories).every((mode) => {
    const { status, ranges } = labels[mode];
    return status === 'marked'
      ? ranges.length > 0
      : ['none', 'unknown'].includes(status) && !ranges.length;
  });
}

// 구간을 단순히 두 조각으로 나누면 같은 자동 표시가 두 번 집계된다.
// 제외된 시간을 길이에서만 빼고 원래 구간의 식별자는 유지한다.
function compareCategory(reference, detected, excluded, windows) {
  const usable = (r) => length(r) - excluded.reduce((sum, e) => sum + overlap(r, e), 0);
  const guesses = detected.filter((r) => usable(r) > 1e-6);
  if (reference.status === 'unknown') return null;
  const matches = [],
    misses = [];
  const remaining = new Set(guesses);
  let common = 0;
  for (const label of reference.ranges) {
    let best = null,
      ratio = 0;
    for (const guess of guesses) {
      const shared = overlap(label, guess);
      common += shared;
      const score = shared / (length(label) + usable(guess) - shared);
      if (remaining.has(guess) && score > ratio) {
        best = guess;
        ratio = score;
      }
    }
    // 한 구간에 후보가 여러 개여도 합집합의 절반 이상 겹친 한 건만 인정한다.
    if (best && ratio >= 0.5 - 1e-8) {
      matches.push({ label, guess: best, ratio });
      remaining.delete(best);
    } else misses.push({ label, unobserved: !intersects(label, windows) });
  }
  const hits = matches.length;
  const union = total(reference.ranges) + guesses.reduce((sum, g) => sum + usable(g), 0) - common;
  return {
    hits,
    misses,
    extras: [...remaining],
    matches,
    ignored: detected.length - guesses.length,
    precision: guesses.length ? hits / guesses.length : null,
    recall: reference.ranges.length ? hits / reference.ranges.length : null,
    overlapSeconds: common,
    timeIoU: union > 0 ? common / union : null,
  };
}

export function compareLabels(labels, result, duration) {
  if (!complete(labels)) throw Error('두 항목을 모두 확인해 주세요.');
  const windows = result.decisions.flatMap((d) => d.windows);
  const scores = {};
  for (const mode of Object.keys(categories)) {
    const guesses = result.intervals
      .filter((i) => i.mode === mode)
      .map(({ start, end }) => ({ start, end }));
    scores[mode] = compareCategory(labels[mode], guesses, labels.excluded, windows);
  }
  // 수동으로 저장할 때도 원본 파일명, 영상과 관절 좌표를 기록하지 않는다.
  return {
    version: 1,
    duration,
    labels,
    scores,
    reviewed: result.reviewed,
    withheld: result.decisions.filter((d) => d.issue).map(({ t, issue }) => ({ t, issue })),
  };
}
