// 개인을 구분할 정보 없이 날짜별 합계와 시간만 기기에 저장한다.
const get = id => document.getElementById(id);
const key = 'gyman.week.v1';
const dateFormat = new Intl.DateTimeFormat('sv-SE',{timeZone:'Asia/Seoul'});
const emptyWeek = ()=>({start:dateFormat.format(new Date()),days:Array(7).fill(null)});
let week = emptyWeek();
let active = 0;
let started = null;
let timer;
let edited = false;
let persistent = true;
const validDate = value => /^\d{4}-\d{2}-\d{2}$/.test(value) && Number.isFinite(Date.parse(value));
const count = n => Number.isInteger(n) && n>=0 && n<=999;
function validEntry(item) {
  return item && count(item.total) && count(item.done) && item.done<=item.total &&
    Array.isArray(item.times) && item.times.length<=item.total &&
    item.times.every(t=>Number.isFinite(t) && t>0 && t<=86400);
}
try {
  const saved = JSON.parse(localStorage.getItem(key));
  if(saved && validDate(saved.start) && Array.isArray(saved.days) && saved.days.length===7 &&
    saved.days.every(item=>item===null || validEntry(item))) week = saved;
} catch {
  persistent = false;
}
function persist(){
  try {
    localStorage.setItem(key,JSON.stringify(week));
    persistent = true;
  } catch {
    persistent = false;
  }
}
function dateOf(i){
  // 브라우저의 시간대가 달라도 7일의 날짜가 바뀌지 않게 한다.
  const date = new Date(week.start+'T00:00:00Z');
  date.setUTCDate(date.getUTCDate()+i);
  return date.toISOString().slice(0,10);
}
function summary() {
  const entries = week.days.filter(Boolean);
  const total = entries.reduce((sum,x)=>sum+x.total,0);
  const done = entries.reduce((sum,x)=>sum+x.done,0);
  const times = entries.flatMap(x=>x.times).sort((a,b)=>a-b);
  const n = times.length;
  const median = n ? (times[Math.floor((n-1)/2)]+times[Math.floor(n/2)])/2 : null;
  const meetsRate = total>0 && done*5>=total*4;
  const meetsTime = n>0 && median<=60;
  get('summary').textContent = entries.length+'일 저장 · 전체 '+total+'회 중 당일 '+done+'회';
  get('rate').textContent = total ? +(100*done/total).toFixed(1)+'%' : '—';
  get('median').textContent = n ? +median.toFixed(2)+'초' : '—';
  get('rateGoal').textContent = '목표 80% 이상'+(total ? (meetsRate?' · 달성':' · 미달'):'');
  get('timeGoal').textContent = '목표 60초 이내'+(n ? (meetsTime?' · 달성':' · 미달'):'');
  const verdict = entries.length<7 ? '7일을 모두 저장하면 최종 결과가 나와요.' :
    (!total || !n) ? '수업 또는 입력 시간 자료가 부족해요.' :
    meetsRate && meetsTime ? '두 목표를 모두 달성했어요.' : '목표에 못 미친 항목을 확인해 주세요.';
  get('result').textContent = verdict+' 입력 시간은 전체 '+total+'회 중 '+n+'회 측정했어요.';
  get('download').disabled = !entries.length;
  get('start').disabled = entries.length>0 || started!==null;
}
function showDay(index){
  active = index;
  edited = false;
  get('start').value = week.start;
  get('days').replaceChildren(...week.days.map((entry,i)=>{
    const button = document.createElement('button');
    button.textContent = (i+1)+'일'+(entry?' ✓':'');
    button.className = i===index?'':'alt';
    button.setAttribute('aria-pressed',String(i===index));
    button.disabled = started!==null;
    button.onclick = ()=>{
      if(!edited || confirm('이날의 저장하지 않은 입력을 버리고 이동할까요?')) showDay(i);
    };
    return button;
  }));
  const record = week.days[index];
  get('day').textContent = dateOf(index)+' 수업';
  get('total').value = record?.total ?? '';
  get('done').value = record?.done ?? '';
  get('samples').value = record?.times.join(', ') ?? '';
  get('hint').textContent = persistent?'':'브라우저 저장을 사용할 수 없어요. 창을 닫기 전에 CSV를 내려받으세요.';
  get('message').textContent = '';
  summary();
}
function stopClock(){
  clearInterval(timer);
  started=null;
  get('clock').textContent='0초';
  get('timer').textContent='측정 시작';
  lock(false);
}
function lock(running){
  for(const button of get('days').children) button.disabled=running;
  get('start').disabled=running || week.days.some(Boolean);
  get('cancel').disabled=!running;
  for(const id of ['save','clear']) get(id).disabled=running;
}
function changing(){
  edited=true;
  get('message').textContent='저장 전';
}
for(const id of ['total','done','samples']) get(id).oninput=changing;
get('start').onchange=()=>{
  if(!validDate(get('start').value)) {
    get('start').value=week.start;
    return;
  }
  week.start=get('start').value;
  get('day').textContent=dateOf(active)+' 수업';
};
get('timer').onclick=()=>{
  if(started===null){
    started=Date.now();
    get('timer').textContent='중지하고 시간 추가';
    timer=setInterval(()=>get('clock').textContent=Math.floor((Date.now()-started)/1000)+'초',250);
    lock(true);
  }else{
    const seconds=Math.max(1,Math.round((Date.now()-started)/1000));
    const samples=get('samples');
    samples.value=[samples.value.trim(),seconds].filter(Boolean).join(', ');
    stopClock();
    changing();
  }
};
get('cancel').onclick=stopClock;
get('save').onclick=()=>{
  const total=get('total').valueAsNumber;
  const done=get('done').valueAsNumber;
  const text=get('samples').value.trim();
  const times=text ? text.split(',').map(x=>/^\d+(\.\d{1,2})?$/.test(x.trim())?Number(x):NaN) : [];
  if(!count(total) || !count(done) || done>total){
    get('hint').textContent='0부터 999 사이의 정수를 입력해 주세요. 당일 기록이 진행한 수업보다 많을 수 없어요.';
    return;
  }
  if(!validEntry({total,done,times})){
    get('hint').textContent='수업 한 번에 하나씩, 0보다 큰 초 단위를 쉼표로 구분해 주세요.';
    return;
  }
  week.days[active]={total,done,times};
  persist();
  showDay(active);
  get('message').textContent=persistent?'저장했어요.':'이 창에서만 보관 중입니다.';
};
get('download').onclick=()=>{
  // 저장되지 않은 날과 진행 수업이 0회인 날은 구별한다.
  const rows=['날짜,진행 수업,당일 기록,측정 건수,입력 시간(초)'];
  week.days.forEach((entry,i)=>rows.push(dateOf(i)+','+(entry ?
    [entry.total,entry.done,entry.times.length,entry.times.join(' / ')].join(',') : ',,,')));
  const csv=new Blob(['\ufeff'+rows.join('\r\n')],{type:'text/csv;charset=utf-8'});
  const link=document.createElement('a');
  link.href=URL.createObjectURL(csv);
  link.download='Gyman-'+week.start+'.csv';
  link.click();
  setTimeout(()=>URL.revokeObjectURL(link.href),1000);
};
get('clear').onclick=()=>{
  if(!confirm('이 브라우저의 7일 기록을 모두 지울까요?')) return;
  try {
    localStorage.removeItem(key);
  } catch {
    get('hint').textContent='브라우저가 저장소 접근을 차단했어요. 브라우저에서 직접 지워 주세요.';
    return;
  }
  week=emptyWeek();
  showDay(0);
};
showDay(0);
