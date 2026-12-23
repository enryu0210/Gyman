// 측정표는 앱 계정과 분리한다. 백업 파일에서도 날짜와 번호, 집계용 숫자만 허용한다.
globalThis.PilotData = (() => {
  'use strict';

  function check(ok, message = '측정표의 날짜, 번호 또는 입력 형식을 확인해 주세요.') {
    if (!ok) throw new Error(message);
  }

  function dateAt(start, offset) {
    // 지역 설정과 일광 절약 시간에 영향을 받지 않게 달력 날짜끼리 계산한다.
    const date = new Date(start + 'T00:00:00Z');
    check(Number.isFinite(date.getTime()));
    date.setUTCDate(date.getUTCDate() + offset);
    return date.toISOString().slice(0, 10);
  }

  function create(start, count, code) {
    check(typeof start === 'string' && /^20\d\d-\d\d-\d\d$/.test(start) && dateAt(start, 0) === start,
      '시작일을 확인해 주세요.');
    check(Number.isInteger(count) && count >= 1 && count <= 99, '트레이너 수는 1~99명으로 입력해 주세요.');
    check(typeof code === 'string' && /^\d{6}$/.test(code), '측정 번호 여섯 자리를 확인해 주세요.');
    return {version:1, start, count, code, rows: Array(count * 7).fill(null)};
  }

  function entry(total, done, times) {
    check(Number.isInteger(total) && total >= 0 && total <= 999, '수업 수는 0~999 사이의 정수로 입력해 주세요.');
    check(Number.isInteger(done) && done >= 0 && done <= total, '당일 기록 수는 0부터 진행 수업 수까지만 가능해요.');
    check(Array.isArray(times) && times.length <= total &&
      times.every(t => Number.isFinite(t) && t >= 0.1 && t <= 86400 && Number.isInteger(t * 10)),
      '수업당 한 번씩 0.1~86400초 사이로 입력해 주세요. 소수 첫째 자리까지 가능해요.');
    return {total, done, times};
  }

  function parseTimes(raw) {
    if (!raw.trim()) return [];
    return raw.split(',').map(part => {
      check(/^\d{1,5}(\.\d)?$/.test(part.trim()), '시간은 숫자와 쉼표로 입력해 주세요.');
      return Number(part);
    });
  }

  function decode(text) {
    let file;
    try { file = JSON.parse(text); } catch { throw new Error('Gyman 측정표 JSON 백업을 선택해 주세요.'); }
    check(file?.version === 1 && Object.keys(file).length === 5 && Array.isArray(file.rows));
    const plan = create(file.start, file.count, file.code);
    check(file.rows.length === plan.rows.length);
    plan.rows = file.rows.map(row => {
      if (row === null) return null;
      check(Object.keys(row).length === 3);
      return entry(row.total, row.done, row.times);
    });
    return plan;
  }

  function merge(plan, incoming) {
    if (!plan) return incoming;
    check(plan.start === incoming.start && plan.count === incoming.count && plan.code === incoming.code,
      '시작일, 트레이너 수와 측정 번호가 모두 일치해야 합니다.');
    // 끝부분에서 충돌해도 앞의 칸이 덮이지 않게 새 배열을 완성한 뒤 한 번에 반영한다.
    const rows = plan.rows.map((current, i) => {
      const next = incoming.rows[i];
      check(!current || !next || JSON.stringify(current) === JSON.stringify(next),
        '담당 ' + (Math.floor(i/7)+1) + '번 ' + (i%7+1) + '일차가 달라요. 해당 일자의 수치를 확인한 뒤 다시 가져오세요.');
      return current ?? next;
    });
    return {...plan, rows};
  }

  function summary(plan) {
    const saved = plan.rows.filter(Boolean);
    const total = saved.reduce((sum, row) => sum + row.total, 0);
    const done = saved.reduce((sum, row) => sum + row.done, 0);
    // 전체 수업을 기준으로 계산해야 하루에 한 수업만 맡은 경우 결과가 부풀지 않는다.
    const times = saved.flatMap(row => row.times).sort((a,b) => a-b);
    const n = times.length;
    const median = n ? Math.round((times[Math.floor((n-1)/2)] + times[Math.floor(n/2)]) * 10) / 20 : null;
    const complete = saved.length === plan.rows.length;
    const meets = complete && total && n ? done * 5 >= total * 4 && median <= 60 : null;
    return {total, done, samples:n, median, saved:saved.length, complete, meets};
  }

  function csv(plan) {
    // 값은 검증한 숫자와 날짜만 내보낸다. 날짜와 번호는 각 행에 반복해 다른 주와 구별한다.
    const lines = ['측정번호,시작일,담당번호,일차,날짜,상태,수업수,당일기록수,시간표본수,입력초(공백구분)'];
    plan.rows.forEach((row, i) => {
      const values = row ? ['저장',row.total,row.done,row.times.length,row.times.join(' ')] : ['미입력','','','',''];
      lines.push(['P'+plan.code,plan.start,Math.floor(i/7)+1,i%7+1,dateAt(plan.start,i%7),...values].join(','));
    });
    return '\uFEFF' + lines.join('\r\n') + '\r\n';
  }

  return {create, entry, parseTimes, dateAt, decode, merge, summary, csv};
})();
