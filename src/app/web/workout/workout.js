import { personalLog } from './personal.js';
import { exercises, countLabel, summarize, compare, report, totals } from './summary.js';
import { archive, filename } from './archive.js';
import { camera } from './camera.js';
import { playback } from './playback.js';

const el = id => document.getElementById(id);
const sets = [], session = {};
const personal = personalLog(sets);
const player = playback(el('player'), el('loop'), el('speed'));
const capture = camera({
  video: el('live'), toggle: el('toggle'), title: el('recordTitle'),
  complete: addSet, cancel: setup,
});
let active = -1, job = 0, busy = false;
const exercise = () => el('exercise').value;
const mb = 1024 * 1024;

function button(label, action, selected = false) {
  const b = document.createElement('button');
  b.textContent = label;
  b.onclick = action;
  b.setAttribute('aria-pressed', String(selected));
  return b;
}

function screen(id) {
  player.reset();
  el('notice').textContent = '';
  for (const panel of document.querySelectorAll('section')) panel.hidden = panel.id !== id;
  el('finish').disabled = !sets.length || busy || id === 'record' || id === 'summary';
  el('history').hidden = busy || id === 'record' || id === 'summary';
  el('history').replaceChildren(...sets.map((s,i) =>
    button(s.number + '세트', () => show(i), id === 'result' && i === active)));
  el('note').hidden = !['result','summary'].includes(id);
  window.scrollTo(0,0);
}

function setup(message = '') {
  capture.close();
  screen('setup');
  el('number').textContent = (sets.length+1) + '세트 준비';
  el('notice').textContent = message;
  el('guide').textContent = (exercise() === 'front' ? '정면' : '측면') +
    '에서 한 사람만 촬영하세요. ' + (exercise() === 'bench'
      ? '어깨부터 손목까지 가리지 마세요.' : '어깨부터 양발까지 화면에 넣으세요.');
  el('camera').disabled = el('choose').disabled = !el('consent').checked || !window.gymanHasPose;
  if (!window.gymanHasPose) el('notice').textContent = '분석 모델이 설치된 웹에서 열어 주세요.';
}

function addSet(file) {
  if (!file || busy || !el('consent').checked) return;
  if (!file.size || file.size > 250*mb || (file.type && !file.type.startsWith('video/'))) {
    setup('250MB 이하의 재생 가능한 영상을 선택하세요.');
    return;
  }
  const record = {number: sets.length+1, exercise: exercise(), file, url: URL.createObjectURL(file)};
  sets.push(record);
  personal.update();
  analyze(sets.length-1);
}

async function analyze(index) {
  if (busy) return;
  busy = true;
  active = index;
  const current = ++job;
  const item = sets[index];
  screen('wait');
  const started = performance.now();
  el('percent').textContent = '영상 확인 중';
  el('wait').querySelector('progress').value = 0;
  let rows = [], error = '';
  try {
    const data = await window.gymanReview(current,item.url,exercises[item.exercise].mode,percent => {
      if (job !== current) return;
      el('wait').querySelector('progress').value = percent;
      el('percent').textContent = percent + '% · ' + Math.round((performance.now()-started)/1000) + '초';
    }, session);
    if (data === 'invalid-duration') {
      if (job !== current) return;
      busy = false;
      removeSet(index);
      setup('2분 이내의 재생 가능한 영상을 선택하세요.');
      return;
    }
    if (data === 'multiple') error = '여러 사람이 보여 분석을 보류했어요.';
    else rows = JSON.parse(data);
  } catch {
    error = '분석하지 못했어요. 영상 형식과 2분 제한을 확인하고 다시 시도하세요.';
  }
  if (job !== current) return;
  busy = false;
  Object.assign(item, summarize(item.exercise,rows), {error, seconds: ((performance.now()-started)/1000).toFixed(1)});
  show(index);
}

function show(i) {
  active = i;
  const s = sets[i];
  screen('result');
  el('exercise').value = s.exercise;
  el('setTitle').textContent = s.number + '세트 · ' + exercises[s.exercise].name;
  el('headline').textContent = s.error || s.text;
  el('counts').textContent = countLabel(s) + ' · 후보 ' + s.events + '개 · 확인 표시 ' +
    s.flags + '곳 · 수동 확인 ' + s.manual + '곳' + (s.seconds ? ' · 분석 ' + s.seconds + '초' : '');
  el('cue').textContent = s.cue;
  el('change').textContent = compare(sets,i);
  const video = el('player');
  video.src = s.url;
  el('detail').textContent = '자동으로 고른 구간이 없어요. 원본을 직접 확인하세요.';
  function choose(clip, autoplay) {
    player.select(clip.time, autoplay);
    el('detail').textContent = [clip.target, clip.detail, clip.guidance].filter(Boolean).join('\n');
    for (const [j,b] of [...el('clips').children].entries())
      b.setAttribute('aria-pressed', String(s.clips[j] === clip));
  }
  el('clips').replaceChildren(...s.clips.map(c =>
    button(c.tag + ' · ' + (c.time/1000).toFixed(2) + '초', () => choose(c,true))));
  el('clips').scrollLeft = 0;
  if (s.clips.length) choose(s.clips[0],false);
  // 일부 브라우저의 녹화 파일은 끝으로 탐색한 후에 길이가 표시된다.
  video.onloadedmetadata = () => {
    if (video.duration !== Infinity) return;
    video.onseeked = () => {
      video.onseeked = null;
      if (s.clips.length) choose(s.clips[0],false);
      else video.currentTime = 0;
    };
    video.currentTime = 1e6;
  };
}

function download(url,name) {
  const link = document.createElement('a');
  link.href = url;
  link.download = name;
  link.click();
}

function removeSet(index) {
  player.reset();
  URL.revokeObjectURL(sets[index].url);
  sets.splice(index,1);
  sets.forEach((s,i) => { s.number = i + 1; });
  active = -1;
}

function release() {
  capture.close();
  player.reset();
  clearTimeout(session.timer);
  session.worker?.terminate();
  session.worker = null;
  for (const s of sets) URL.revokeObjectURL(s.url);
  sets.length = 0;
  personal.reset();
  active = -1;
  el('consent').checked = false;
  for (const id of ['clips','cards','headline','detail','counts','cue','change','setTitle','total','totals'])
    el(id).replaceChildren();
}

for (const [key,config] of Object.entries(exercises))
  el('exercise').add(new Option(config.name,key));
el('exercise').onchange = el('consent').onchange = () => setup();
el('choose').onclick = () => el('file').click();
for (const input of [el('file'),el('mobile')]) input.onchange = () => {
  const file = input.files[0];
  input.value = '';
  addSet(file);
};
el('camera').onclick = () => {
  if (!navigator.mediaDevices?.getUserMedia || !window.MediaRecorder || matchMedia("(pointer: coarse)").matches) {
    el('mobile').click();
    return;
  }
  screen('record');
  el('toggle').disabled = true;
  capture.open();
};
el('cancelCamera').onclick = () => setup();
el('next').onclick = el('resume').onclick = () => setup();
el('stop').onclick = () => {
  if (!busy) return;
  window.gymanStopReview(job++);
  busy = false;
  const s = sets[active];
  Object.assign(s, summarize(s.exercise,[]), {error:'분석을 중단했어요.',seconds:null});
  show(active);
};
el('discard').onclick = () => {
  if (!confirm('이 탭에서 선택한 세트만 지울까요? 이후 번호와 비교 결과도 다시 계산해요.')) return;
  removeSet(active);
  setup();
};
el('retry').onclick = () => analyze(active);
el('save').onclick = () => {
  const s = sets[active];
  download(s.url,filename(s));
};
el('finish').onclick = () => {
  screen('summary');
  personal.update();
  el('total').textContent = sets.length + '세트 · ' + new Set(sets.map(s=>s.exercise)).size +
    '개 분석 유형 · 측정 장면 ' + sets.reduce((n,s)=>n+s.measured,0) + '개';
  el('totals').textContent = totals(sets);
  el('cards').replaceChildren(...report(sets).split('\n\n').map((line,i) => button(line,()=>show(i))));
};
function reportFile() {
  const content = ['GYMAN · 운동 리포트',new Date().toLocaleString('ko-KR'),el('total').textContent,
    totals(sets), report(sets),el('note').textContent].join('\n\n');
  return new Blob(['\ufeff',content],{type:'text/plain;charset=utf-8'});
}
function saveFile(file, extension) {
  const url = URL.createObjectURL(file);
  download(url,'Gyman-'+new Date().toLocaleDateString('sv-SE')+extension);
  setTimeout(()=>URL.revokeObjectURL(url),30000);
}
el('export').onclick = () => saveFile(reportFile(),'.txt');
el('bundle').onclick = async () => {
  const submit = el('bundle');
  const label = submit.textContent;
  const first = sets[0];
  submit.disabled = true;
  try {
    const zip = await archive(sets,reportFile(),(n,total) => {
      submit.textContent = '묶는 중 ' + (n+1) + ' / ' + total;
    });
    if (first === sets[0]) saveFile(zip,'.zip');
  } catch (error) {
    el('notice').textContent = error instanceof RangeError ? error.message : '묶지 못했어요. 원본을 개별 저장하세요.';
  } finally {
    submit.disabled = false;
    submit.textContent = label;
  }
};
el('clear').onclick = () => {
  if (!confirm('이 탭의 영상과 분석 결과를 지울까요? 기기에 저장한 파일은 유지돼요.')) return;
  release();
  setup();
};
window.addEventListener('beforeunload',e=>{
  if (sets.length || !el('record').hidden) { e.preventDefault(); e.returnValue = ''; }
});
window.addEventListener('pagehide',()=>{
  window.gymanStopReview(job++);
  busy = false;
  release();
  setup();
});
setup();
