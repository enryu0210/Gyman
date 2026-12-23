// 수업 시간은 이 페이지를 떠나도 계속 흐른다. 저장 전 담당자 전환과 중복 탭을 방지한다.
(() => {
  'use strict';
  const data = globalThis.PilotData;
  const get = id => document.getElementById(id);
  const storageKey = 'gyman.center-pilot.v1';
  const today = new Intl.DateTimeFormat('sv-SE', {timeZone:'Asia/Seoul'}).format(new Date());
  let plan = null;
  let snapshot = null;
  let active = 0;
  let edited = false;
  let started = null;
  let clock;
  let changedElsewhere = false;

  // 연결이 느려도 사용자가 입력한 날짜와 번호를 초기값으로 덮지 않도록 준비 후 화면을 연다.
  get('start').value = today;
  get('code').value = String(100000 + Math.floor(Math.random()*900000));

  function warn(message) {
    get('warning').textContent = message;
  }

  function stale() {
    changedElsewhere = true;
    warn('다른 탭의 변경을 발견했어요. 여기서는 백업만 저장하고 다시 열어 주세요.');
  }
  window.addEventListener('storage', event => {
    if (event.key === storageKey || event.key === null) stale();
  });
  window.addEventListener('beforeunload', event => {
    if (edited || started !== null) {
      event.preventDefault();
      event.returnValue = true;
    }
  });

  function commit(next) {
    if (changedElsewhere) throw new Error('변경된 자료가 있습니다. 백업 후 다시 열어 주세요.');
    try {
      if (localStorage.getItem(storageKey) !== snapshot) {
        stale();
        throw new Error('다른 탭의 변경이 있습니다.');
      }
      const value = JSON.stringify(next);
      if (next) localStorage.setItem(storageKey, value);
      else localStorage.removeItem(storageKey);
      snapshot = next ? value : null;
      warn('');
    } catch (error) {
      if (changedElsewhere) throw error;
      if (!next && snapshot !== null) throw new Error('기기에서 삭제하지 못했어요. 브라우저의 사이트 저장 설정을 확인하세요.');
      warn('브라우저에 저장할 수 없어요. 이 창을 닫기 전에 반드시 백업을 저장하세요.');
    }
    plan = next;
  }

  function renderReport() {
    const s = data.summary(plan);
    get('range').textContent = plan.start+' ~ '+data.dateAt(plan.start,6)+' · '+plan.count+'명 · 측정 번호 '+plan.code;
    get('rate').textContent = s.total ? +(s.done*100/s.total).toFixed(1)+'%' : '—';
    get('median').textContent = s.samples ? s.median+'초' : '—';
    get('summary').textContent = '진행 '+s.total+'회 중 당일 기록 '+s.done+'회 · 입력 시간 '+s.samples+'회 측정';
    get('verdict').textContent = !s.complete ? '모든 담당자의 7일 기록이 필요합니다.' :
      s.meets === null ? '수업 또는 입력 시간 자료가 부족합니다.' :
      s.meets ? '두 목표를 모두 달성했습니다.' : '목표에 못 미친 항목을 확인하세요.';
    get('progress').max = plan.rows.length;
    get('progress').value = s.saved;
    const missing = [];
    for (let i=0; i<plan.count; i++) {
      const blanks = plan.rows.slice(i*7,i*7+7).filter(row => !row).length;
      if (blanks) missing.push((i+1)+'번 '+blanks+'일');
    }
    get('missing').textContent = s.saved+'/'+plan.rows.length+'칸 저장'+(missing.length ? ' · 미입력 '+missing.join(', ') : '');
    get('csv').disabled = !s.saved;
    get('print').disabled = !s.saved;
    get('backup').disabled = false;
  }

  function select(index) {
    if (started !== null) return;
    if (edited && !confirm('저장하지 않은 입력을 버리고 이동할까요?')) {
      get('trainer').value = String(Math.floor(active/7));
      return;
    }
    active = index;
    edited = false;
    const trainer = Math.floor(active/7);
    get('trainer').value = String(trainer);
    get('days').replaceChildren(...Array.from({length:7}, (_,day) => {
      const button = document.createElement('button');
      const target = trainer*7+day;
      button.textContent = (day+1)+'일';
      const saved = document.createElement('span');
      saved.textContent = plan.rows[target] ? '저장' : '·';
      button.append(saved);
      button.setAttribute('aria-pressed',String(target === active));
      button.onclick = () => select(target);
      return button;
    }));
    const row = plan.rows[active];
    get('date').textContent = '담당 '+(trainer+1)+'번 · '+data.dateAt(plan.start,active%7);
    get('total').value = row?.total ?? '';
    get('done').value = row?.done ?? '';
    get('times').value = row?.times.join(', ') ?? '';
    get('status').textContent = '';
    renderReport();
  }

  function openPlan(index) {
    get('setup').hidden = true;
    get('board').hidden = false;
    get('trainer').replaceChildren(...Array.from({length:plan.count}, (_,i) => new Option((i+1)+'번',String(i))));
    const currentDay = Array.from({length:7}, (_,i) => data.dateAt(plan.start,i)).indexOf(today);
    select(index ?? Math.max(0,currentDay));
  }

  get('begin').onclick = () => {
    try {
      commit(data.create(get('start').value, get('count').valueAsNumber, get('code').value));
      openPlan();
    } catch (error) { warn(error.message); }
  };
  get('trainer').onchange = event => select(Number(event.target.value)*7 + active%7);
  function markEdited() {
    edited = true;
    get('status').textContent = '저장 전';
  }
  for (const id of ['total','done','times']) get(id).oninput = markEdited;

  function toggleTimer(running) {
    for (const button of get('days').children) button.disabled = running;
    for (const id of ['trainer','save','clear','restore']) get(id).disabled = running;
    get('timer').textContent = running ? '중지하고 추가' : '측정 시작';
    get('cancel').disabled = !running;
    if (!running) {
      clearInterval(clock);
      started = null;
      get('clock').textContent = '0초';
    }
  }
  get('timer').onclick = () => {
    if (started === null) {
      started = Date.now();
      toggleTimer(true);
      clock = setInterval(() => get('clock').textContent = Math.floor((Date.now()-started)/1000)+'초',250);
      return;
    }
    const seconds = Math.max(0.1, Math.round((Date.now()-started)/100)/10);
    toggleTimer(false);
    const field = get('times');
    field.value = field.value.trim() ? field.value.trim()+', '+seconds : seconds;
    markEdited();
  };
  get('cancel').onclick = () => toggleTimer(false);
  get('save').onclick = () => {
    try {
      const rows = plan.rows.slice();
      rows[active] = data.entry(get('total').valueAsNumber,get('done').valueAsNumber,data.parseTimes(get('times').value));
      if (plan.rows[active] && edited &&
          !confirm(get('date').textContent+'에 저장한 기록을 바꿀까요?')) return;
      commit({...plan,rows});
      edited = false;
      select(active);
      get('status').textContent = '측정표에 반영했어요.';
    } catch (error) { get('status').textContent = error.message; }
  };

  function savedOnly() {
    if (!edited && started === null) return true;
    get('fileStatus').textContent = '측정을 마치고 이날 기록을 먼저 저장하세요.';
    return false;
  }
  function download(ext, mime, contents) {
    if (!savedOnly()) return;
    const file = new Blob([contents],{type:mime+';charset=utf-8'});
    const link = document.createElement('a');
    link.href = URL.createObjectURL(file);
    link.download = 'Gyman-'+plan.start+'-P'+plan.code+'.'+ext;
    link.click();
    setTimeout(() => URL.revokeObjectURL(link.href),30000);
    get('fileStatus').textContent = '다운로드 폴더에서 파일을 확인하세요.';
  }
  get('backup').onclick = () => download('json','application/json',JSON.stringify(plan));
  get('csv').onclick = () => download('csv','text/csv',data.csv(plan));
  get('print').onclick = () => { if (savedOnly()) window.print(); };
  get('restore').onclick = () => { if (savedOnly()) get('file').click(); };
  get('file').onchange = async event => {
    const file = event.target.files[0];
    if (!file) return;
    event.target.value = '';
    try {
      if (file.size > 8*1024*1024) throw new Error('백업 파일은 8MB 이하여야 합니다.');
      const incoming = data.decode(await file.text());
      if (!savedOnly()) return;
      const next = data.merge(plan,incoming);
      const added = data.summary(next).saved - (plan ? data.summary(plan).saved : 0);
      if (!confirm(incoming.start+' 시작 · '+incoming.count+'명 · 측정 번호 '+incoming.code+'의 기록 '+added+'칸을 가져올까요?')) return;
      const index = plan ? active : undefined;
      commit(next);
      openPlan(index);
      get('fileStatus').textContent = '새로 반영한 기록 '+added+'칸 · 중복은 제외했어요.';
    } catch (error) { get('fileStatus').textContent = error.message; }
  };
  get('clear').onclick = () => {
    if (!confirm('이 브라우저의 모든 담당자 기록을 지울까요? 내려받은 백업은 남습니다.')) return;
    try {
      commit(null);
      edited = false;
      location.reload();
    } catch (error) { get('fileStatus').textContent = error.message; }
  };

  try {
    snapshot = localStorage.getItem(storageKey);
    if (snapshot !== null) {
      plan = data.decode(snapshot);
      openPlan();
    }
  } catch {
    if (snapshot !== null) {
      get('begin').disabled = true;
      get('restore').disabled = true;
      warn('기존 자료를 읽지 못했어요. 별도 백업이 있는지 확인한 후 측정표를 삭제하고 복원하세요.');
    } else {
      warn('브라우저 저장을 사용할 수 없어요. 창을 닫기 전에 반드시 백업하세요.');
    }
  } finally {
    get('setup').hidden = plan !== null;
    get('export').hidden = false;
  }
})();
