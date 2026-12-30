// 최저점 전후 0.1초는 표본 시각의 작은 차이로 방향이 뒤집히지 않게 묶는다.
const phases = ['하강', '최저점', '상승'];
const parts = { knees: '무릎 모임', balance: '골반 기울기 변화' };
const phaseAt = (time, bottom) => time < bottom - 0.100001 ? 0 : time > bottom + 0.100001 ? 2 : 1;

function inspect(decision, samples, intervals, index) {
  const { t, windows, issue } = decision;
  const groups = phases.map(() => []);
  // 가림 뒤의 다른 동작을 같은 반복에 합치지 않는다.
  const window = windows.find(({ start, end }) => start <= t && t <= end);
  const rep = { t, index, groups, flags: [], issue: issue || (!window ? 'short' : null) };
  if (rep.issue) return rep;
  const frames = samples.filter((s) => s.t >= window.start && s.t <= window.end);
  const bottom = frames.find((s) => s.t === t);
  if (!bottom) return { ...rep, issue: 'short' };
  for (const frame of frames) {
    const phase = phaseAt(frame.t, t);
    // 도중에 끝난 영상이나 정지 자세에서 시간만으로 상승을 추정하지 않는다.
    if (phase === 1 || frame.leg > bottom.leg) groups[phase].push(frame.t);
  }
  rep.flags = intervals.filter(({ peak }) => groups[phaseAt(peak, t)].includes(peak));
  return rep;
}

function describe({ index, flags, groups, issue }) {
  const prefix = (index + 1) + '번째 최저점';
  if (issue) return prefix;
  return prefix + ' · ' + groups.map((times, i) => {
    const modes = new Set(flags.filter(({ start, end }) =>
      times.some((time) => start <= time && time <= end)).map((flag) => parts[flag.mode]));
    const result = times.length ? [...modes].join(', ') || '표시 없음' : '보류';
    return phases[i] + ' ' + result;
  }).join(' / ');
}

function pattern(reps) {
  // 중간의 보류 장면을 건너뛰어 첫 동작과 마지막 동작을 바꿔 세지 않는다.
  const ends = [...reps.slice(0, 2), ...reps.slice(-2)];
  if (reps.length < 4 || ends.some((r) => r.issue || r.groups.some((g) => !g.length)))
    return '앞뒤 비교 보류 · 최저점이 4개 이상이고 처음과 마지막 각 2개의 세 구간이 보여야 해요.';
  const changes = Object.entries(parts).map(([mode, name]) => {
    const count = (pair) => pair.filter((r) => r.flags.some((f) => f.mode === mode)).length;
    return name + ' ' + count(ends.slice(0, 2)) + '→' + count(ends.slice(2)) + '회';
  });
  return '처음 2개 → 마지막 2개 · ' + changes.join(', ') + '. 피로 여부는 직접 확인해 주세요.';
}

function draft(mode, phase) {
  const cue = mode === 'knees'
    ? '무릎이 안쪽으로 모이는 모습이 보여요. 발끝과 무릎의 방향을 함께 확인해 보세요.'
    : '양쪽 골반의 높이 차이가 달라져요. 양발을 고정하고 골반의 움직임을 함께 확인해 보세요.';
  return ['내려갈 때', '가장 낮은 지점에서', '올라올 때'][phase] + ' ' + cue;
}

export function reviewSquats(decisions, intervals, samples, advice) {
  const reps = decisions.map((decision, i) => inspect(decision, samples, intervals, i));
  const rows = [];
  for (const rep of reps) {
    const detail = describe(rep);
    const target = rep.issue || rep.groups.some((group) => !group.length)
      ? '정면 기준 보류 · 세 구간이 모두 필요해요.'
      : '정면 기준 ' + (2 - new Set(rep.flags.map((f) => f.mode)).size) +
        '/2 충족 · 무릎 모임과 골반 기울기 변화가 지속되지 않는지 봐요.';
    for (const { peak, mode, value } of rep.flags) {
      const phase = phaseAt(peak, rep.t);
      const unit = mode === 'knees' ? '% (발목 대비 간격 감소)' : '° (발목선 보정)';
      rows.push({ rep: rep.index, kind: mode, time: Math.round(peak * 1000), draft: draft(mode, phase),
        target, detail: phases[phase] + ' · ' + Math.round(Math.abs(value)) + unit + '\n' + detail });
    }
    if (!rep.flags.some(({ peak }) => Math.abs(peak - rep.t) < 0.1)) {
      rows.push({ rep: rep.index, kind: 'bottom', time: Math.round(rep.t * 1000), detail, target,
        guidance: rep.issue ? advice[rep.issue] : null,
        draft: rep.issue ? null : '가장 낮은 지점에서 무릎 방향과 양쪽 골반 높이를 함께 확인해 보세요.' });
    }
  }
  rows.sort((a, b) => a.time - b.time);
  if (rows.length) rows[0].trend = pattern(reps);
  return rows;
}
