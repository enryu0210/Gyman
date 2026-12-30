export const exercises = {
  front: { mode: -1, name: '스쿼트 · 정면', metric: '무릎 간격 변화', unit: '%', cue: '같은 발 간격에서 무릎과 골반의 움직임을 확인하세요.' },
  side: { mode: -2, name: '스쿼트 · 측면', metric: '정강이 대비 깊이', unit: '%', cue: '같은 위치에서 촬영하고 최저점 높이를 비교하세요.' },
  deadlift: { mode: -3, name: '데드리프트', metric: '시작 고관절', unit: '°', cue: '들기 시작할 때와 일어설 때의 몸통 각도를 비교하세요.' },
  lunge: { mode: -4, name: '런지', metric: '앞 무릎', unit: '°', cue: '앞발부터 뒷발까지 보이게 두고 내려간 순간을 확인하세요.' },
  bench: { mode: -5, name: '벤치프레스', metric: '하단 팔꿈치', unit: '°', cue: '옆에서 어깨와 팔꿈치, 손목이 함께 보이는지 확인하세요.' },
};

function median(sorted) {
  const i = Math.floor(sorted.length / 2);
  return (sorted[i] + sorted[sorted.length - 1 - i]) / 2;
}

export function summarize(exercise, rows) {
  const config = exercises[exercise];
  // 한 반복의 여러 표시가 중앙값과 측정 횟수에 중복 반영되지 않도록 한다.
  const byRep = new Map();
  rows.forEach((row,index) => {
    if (!row.guidance && Number.isFinite(row.measured)) {
      const key = row.rep ?? index;
      if (!byRep.has(key) || row.kind === 'bottom') byRep.set(key,row);
    }
  });
  const measured = [...byRep.values()];
  const values = measured.map(r => r.measured).sort((a,b) => a-b);
  const center = values.length ? median(values) : null;
  // 같은 최저점의 무릎·골반 표시를 여러 번의 운동으로 집계하지 않는다.
  const events = new Set(rows.map((r,i) => r.rep ?? i)).size;
  const clips = rows.map(r => {
    let tag = '측정 장면';
    if (r.guidance) tag = '수동 확인';
    else if (r.kind === 'knees') tag = '무릎 모임';
    else if (r.kind === 'balance') tag = '골반 기울기';
    else if (r.checkFinish) tag = '마무리 확인';
    else if (r.depthStatus === 'above') tag = '깊이 확인';
    else if (values.length >= 3 && Number.isFinite(r.measured) && Math.abs(r.measured-center) > 5)
      tag = '세트 중앙값과 차이';
    const priority = r.guidance ? 1 : tag === '측정 장면' ? 2 : 0;
    return {...r,tag,priority};
  }).sort((a,b) => a.priority - b.priority || a.time - b.time);
  const flags = clips.filter(r => r.priority === 0);
  const manual = clips.filter(r => r.guidance).length;
  const first = flags[0];
  let cue = config.cue;
  if (!rows.length) cue = '구도와 촬영 방향을 확인하고 한 동작 전체가 보이게 촬영하세요.';
  else if (first?.tag === '세트 중앙값과 차이') cue = config.metric + ' 차이가 큰 장면을 먼저 비교하세요.';
  else if (first?.draft) cue = first.draft;
  else if (manual && !values.length) cue = '판단 보류 · ' + (exercise === 'front' ? clips[0].guidance : config.cue);
  const text = center === null ? '측정 보류' : config.metric + ' 중앙값 ' + center + config.unit;
  return { events, measured: values.length, center, flags: flags.length, manual, clips, cue, text };
}

export function compare(sets, index) {
  const current = sets[index];
  const prior = sets.slice(0,index).reverse().find(s => s.exercise === current.exercise);
  if (!prior) return '같은 운동과 방향의 첫 세트예요.';
  const prefix = prior.number + '세트 대비 ';
  if (prior.center == null || current.center == null) return prefix + '비교 보류 · 양쪽 모두 측정값이 필요해요.';
  const delta = current.center - prior.center;
  const unit = exercises[current.exercise].unit === '%' ? '%p' : '°';
  return prefix + (delta > 0 ? '+' : '') + delta + unit +
    ' · 확인 표시 ' + prior.flags + ' → ' + current.flags + '곳';
}

// 수동 확인과 재촬영은 결과에 포함하되 정확도나 성공률로 환산하지 않는다.
export function countLabel(s) {
  const held = s.events - s.measured;
  return '측정된 반복 ' + s.measured + '회 · 판단 보류 ' + held + '개';
}

export function report(sets) {
  return sets.map((s,i) => [
    s.number + '세트 · ' + exercises[s.exercise].name,
    s.error || s.text,
    countLabel(s),
    '후보 ' + s.events + '개 · 측정 ' + s.measured + '개 · 확인 표시 ' + s.flags + '곳 · 수동 확인 ' + s.manual + '곳',
    compare(sets,i),
    s.cue,
    ...s.clips.filter(c => c.priority < 2).map(c => (c.time/1000).toFixed(2) + '초 · ' + c.tag),
  ].join('\n')).join('\n\n');
}

// 다른 종목과 방향의 각도를 서로 평균하지 않는다.
export function totals(sets) {
  const groups = new Map();
  for (const s of sets) {
    const group = groups.get(s.exercise) ?? {count:0, flags:0, manual:0, empty:0};
    group.count++;
    group.flags += s.flags;
    group.manual += s.manual;
    if (!s.events) group.empty++;
    groups.set(s.exercise,group);
  }
  return [...groups].map(([key,g]) => exercises[key].name + ' · ' + g.count + '세트\n' +
    '확인 표시 ' + g.flags + '곳 · 수동 확인 ' + g.manual + '곳 · 후보 없음 ' + g.empty + '세트').join('\n\n');
}
