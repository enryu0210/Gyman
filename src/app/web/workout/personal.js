// 시간별 좌표나 영상 객체가 나중에 추가되더라도 이 목록에 포함된 요약만 보낸다.
export function numericSets(sets) {
  return sets.map(({exercise,events,measured,flags,manual,center}) =>
    ({exercise,events,measured,flags,manual,center}));
}

export function personalLog(sets) {
  const key = location.hash.slice(1);
  if (!/^[a-f0-9-]{36}$/.test(key) || !window.BroadcastChannel || !crypto.randomUUID)
    return {reset(){}, update(){}};
  const panel = document.getElementById('personal');
  const status = document.getElementById('syncStatus');
  const save = document.getElementById('sync');
  const channel = new BroadcastChannel('gyman-log-' + key);
  let id, date, timer, pending, saved;
  panel.hidden = false;
  function reset() {
    id = date = pending = saved = null;
    clearTimeout(timer);
    save.disabled = false;
    status.textContent = '';
  }
  function update() {
    if (!id && sets.length) {
      id = crypto.randomUUID();
      const now = new Date();
      date = new Date(now.getTime()-now.getTimezoneOffset()*60000).toISOString().slice(0,10);
    }
    if (pending) return;
    const same = saved === JSON.stringify(numericSets(sets));
    status.textContent = same ? '저장했어요. 셀프 운동 기록에서 추세를 확인하세요.' :
      saved ? '세트가 변경됐어요. 다시 저장하세요.' : '';
    save.disabled = same;
  }
  channel.onmessage = ({data}) => {
    if (!pending || data?.request !== pending.request) return;
    clearTimeout(timer);
    if (data.ok) saved = pending.snapshot;
    pending = null;
    save.disabled = false;
    if (data.ok) update();
    else status.textContent = '저장 실패 · 로그인과 건강정보 동의, 연결 상태를 확인하세요.';
  };
  save.onclick = () => {
    if (!sets.length || pending) return;
    if (sets.length > 100) {
      status.textContent = '운동 한 건은 100세트까지 저장할 수 있어요.';
      return;
    }
    const rows = numericSets(sets);
    pending = {request:crypto.randomUUID(),snapshot:JSON.stringify(rows)};
    save.disabled = true;
    status.textContent = '셀프 운동 기록 탭을 열어 두세요. 저장 중이에요.';
    channel.postMessage({request:pending.request, payload:JSON.stringify({id,date,sets:rows})});
    timer = setTimeout(() => {
      pending = null;
      save.disabled = false;
      status.textContent = '저장 확인 대기 시간이 지났어요. 기존 셀프 운동 기록 탭을 확인한 뒤 다시 시도하세요.';
    },20000);
  };
  return {reset,update};
}
