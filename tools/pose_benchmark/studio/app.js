import { analyze, loadVideo, seek } from './analysis.js';
import { poseAt } from './motion.js';
import { createReview } from './review.js';
import { displayGuides, drawGuides } from './guides.js';
import { showFrame, thumbnail, timeText, showMarkerTimes, renderFrame } from './player.js';

const el = (id) => document.getElementById(id);
const video = el('video');
const controls = document.querySelector('.controls');
const notice = document.querySelector('.notice');
let job,
  objectUrl,
  animation,
  ready = false;
let samples = [],
  scenes = [];
let preview = null;
let pausedTime = null;
const review = createReview(jump, paint);

function updatePlayback() {
  const play = video.paused || video.ended;
  el('toggle').setAttribute('aria-label', play ? '재생' : '일시 정지');
  el('toggle')
    .querySelector('use')
    .setAttribute('href', play ? '#play' : '#pause');
}

function paint() {
  if (!ready || video.seeking) return;
  // 일부 디코더는 같은 장면으로 이동해도 수 ms 다른 시각을 보고한다.
  // 직접 선택한 장면은 분석에 쓴 표본 시각으로 수치와 비교 기준을 맞춘다.
  const time = pausedTime ?? video.currentTime;
  const points = poseAt(samples, time);
  const guide = review.update(points, time);
  showFrame(video, points, samples, scenes, true, time);
  displayGuides(el('guides'), video, el('overlay').checked ? points : null, guide);
}

function refresh() {
  paint();
  if (!video.paused) animation = requestAnimationFrame(refresh);
}

function release() {
  // 파일을 바꾸면 이전 워커와 프레임, 로컬 영상 주소가 다음 분석까지 남지 않게 한다.
  ready = false;
  job?.abort();
  video.pause();
  cancelAnimationFrame(animation);
  video.removeAttribute('src');
  video.load();
  if (objectUrl) URL.revokeObjectURL(objectUrl);
  objectUrl = null;
  pausedTime = null;
  preview = null;
  samples = [];
  scenes = [];
  review.setData([], [], 1);
  for (const id of ['screen', 'ambient', 'chart', 'guides']) {
    const canvas = el(id);
    const ctx = canvas.getContext('2d');
    ctx.resetTransform();
    ctx.clearRect(0, 0, canvas.width, canvas.height);
  }
  el('list').replaceChildren();
  el('marks').replaceChildren();
  controls.disabled = true;
  el('graphTime').disabled = true;
  el('count').hidden = true;
  el('weak').hidden = true;
  el('progress').hidden = true;
  el('current').textContent = '';
  el('scrub').value = 0;
  el('scrub').style.setProperty('--played', '0%');
  for (const id of ['duration', 'middle', 'end', 'now']) el(id).textContent = '00:00';
  updatePlayback();
}

function message(text) {
  el('summary').hidden = false;
  el('summary').textContent = text;
}

function problem(text) {
  release();
  notice.hidden = false;
  el('problem').textContent = text;
  message('예시 영상으로 시작하거나 다른 파일을 선택해 주세요.');
  // 아래쪽 그래프를 보거나 화면을 돌린 뒤에도 오류 안내와 다시 열기 버튼이 보여야 한다.
  notice.scrollIntoView({ block: 'nearest' });
}

function jump(time) {
  if (!ready) return;
  video.pause();
  pausedTime = Math.min(video.duration, Math.max(0, time));
  video.currentTime = pausedTime;
  paint();
}

async function download(scene, button, signal) {
  // 저장 중에도 재생 위치를 바꾸지 않도록 원본의 해당 프레임만 별도로 디코딩한다.
  const source = document.createElement('video');
  source.muted = true;
  const withPose = el('overlay').checked;
  // 저장 도중 다른 항목으로 전환해도 요청한 장면과 측정선의 조합을 유지한다.
  const guide = withPose ? review.guide(scene.points, scene.t) : null;
  source.playsInline = true;
  source.setAttribute('aria-hidden', 'true');
  el('stage').append(source);
  button.disabled = true;
  try {
    await loadVideo(source, video.src, signal);
    await seek(source, scene.t, signal);
    const canvas = document.createElement('canvas');
    renderFrame(canvas, source, withPose ? scene.points : null);
    if (guide) {
      const { width, height } = canvas;
      drawGuides(
        canvas.getContext('2d'),
        scene.points,
        guide,
        width,
        height,
        width / height,
        Math.min(width / 360, height / 420),
      );
    }
    const file = await new Promise((resolve) => canvas.toBlob(resolve, 'image/png'));
    signal.throwIfAborted();
    if (!file) throw Error();
    const link = document.createElement('a');
    link.href = URL.createObjectURL(file);
    link.download = 'Gyman-squat-' + scene.t.toFixed(2) + (withPose ? '-pose' : '') + '.png';
    link.click();
    setTimeout(() => URL.revokeObjectURL(link.href), 1000);
  } catch {
    if (!signal.aborted) message('저장하지 못했습니다. 해당 장면을 다시 선택해 주세요.');
  } finally {
    source.removeAttribute('src');
    source.load();
    source.remove();
    button.disabled = false;
  }
}

async function fillList(signal) {
  const rows = document.createDocumentFragment();
  for (const [i, scene] of scenes.entries()) {
    await seek(video, scene.t, signal);
    signal.throwIfAborted();
    const row = el('row').content.cloneNode(true);
    thumbnail(row.querySelector('canvas'), video, scene.points);
    row.querySelector('.ordinal').textContent = '장면 ' + String(i + 1).padStart(2, '0');
    row.querySelector('.timestamp').textContent = timeText(scene.t);
    row.querySelector('.jump').onclick = () => {
      jump(scene.t);
      // 한 열 화면에서 목록을 내려본 뒤에는 선택한 장면이 화면 밖에 남지 않게 한다.
      if (window.matchMedia('(max-width: 860px)').matches) {
        el('player').scrollIntoView({ block: 'nearest' });
      }
    };
    const save = row.querySelector('.download');
    save.setAttribute('aria-label', '장면 ' + (i + 1) + ' PNG 저장');
    save.onclick = () => download(scene, save, signal);
    rows.append(row);
  }
  await seek(video, scenes[0]?.t ?? 0, signal);
  signal.throwIfAborted();
  pausedTime = scenes[0]?.t ?? 0;
  el('list').replaceChildren(rows);
  showMarkerTimes(scenes, video.duration);
  el('count').textContent = scenes.length;
  el('count').hidden = false;
  if (scenes.length) message('장면을 누르면 영상이 그 순간에 멈춰요.');
  else if (samples.some((frame) => frame.points))
    message(
      '내려갔다 올라오는 구간이 뚜렷하지 않아요. 서 있는 자세부터 촬영한 영상을 선택해 주세요.',
    );
  else message('전신을 찾지 못했어요. 어깨부터 발목까지 보이는 영상을 선택해 주세요.');
}

function progress(value, label) {
  const percent = Math.round(value * 100);
  el('percent').textContent = percent + '%';
  el('progress').querySelector('progress').value = percent;
  if (el('status').textContent !== label) el('status').textContent = label;
}

async function openClip(file) {
  release();
  job = new AbortController();
  const { signal } = job;
  el('demo').hidden = !file;
  el('source').textContent = file ? '내 영상' : '예시 영상';
  el('summary').hidden = true;
  el('progress').hidden = false;
  notice.hidden = true;
  progress(0, '영상을 준비하고 있어요');
  try {
    if (file) objectUrl = URL.createObjectURL(file);
    await loadVideo(video, objectUrl ?? '/example.mp4', signal);
    signal.throwIfAborted();
    el('duration').textContent = el('end').textContent = timeText(video.duration, false);
    el('middle').textContent = timeText(video.duration / 2, video.duration % 2 !== 0);
    for (const id of ['scrub', 'graphTime']) el(id).max = video.duration;
    el('rate').value = '1';
    video.playbackRate = 1;
    showFrame(video, null, [], [], false);
    progress(0, '자세 인식 모델을 준비하고 있어요');
    const result = await analyze(video, signal, (state) => {
      signal.throwIfAborted();
      samples = state.frames;
      preview = state.pose.points;
      showFrame(video, preview, samples, [], false);
      progress(
        state.progress,
        state.refining ? '최저점을 자세히 찾고 있어요' : '관절의 움직임을 분석하고 있어요',
      );
    });
    signal.throwIfAborted();
    samples = result.samples;
    scenes = result.scenes;
    progress(1, '장면을 정리하고 있어요');
    await fillList(signal);
    signal.throwIfAborted();
    review.setData(samples, scenes, video.videoWidth / video.videoHeight);
    ready = true;
    el('progress').hidden = true;
    controls.disabled = false;
    el('graphTime').disabled = false;
    paint();
  } catch (error) {
    if (!signal.aborted)
      problem(
        error instanceof DOMException
          ? '영상을 열 수 없습니다. 다른 영상을 선택해 주세요.'
          : error.message,
      );
  }
}

function toggle() {
  if (!ready) return;
  if (video.paused) {
    const { signal } = job;
    video.play().catch((e) => {
      if (!signal.aborted && e.name !== 'AbortError')
        message('재생할 수 없는 영상입니다. 다른 영상을 선택해 주세요.');
    });
  } else video.pause();
}
video.addEventListener('play', () => {
  pausedTime = null;
  updatePlayback();
  cancelAnimationFrame(animation);
  refresh();
});
video.addEventListener('pause', () => {
  cancelAnimationFrame(animation);
  updatePlayback();
  paint();
});
video.addEventListener('seeked', paint);
el('choose').onclick = () => el('file').click();
el('file').onchange = (event) => {
  const file = event.target.files[0];
  event.target.value = '';
  if (file) openClip(file);
};
el('demo').onclick = el('reset').onclick = () => openClip();
el('stop').onclick = () => problem('분석을 중지했습니다.');
el('toggle').onclick = el('screen').onclick = toggle;
el('prev').onclick = () => jump((pausedTime ?? video.currentTime) - 0.2);
el('next').onclick = () => jump((pausedTime ?? video.currentTime) + 0.2);
el('rate').onchange = () => {
  video.playbackRate = Number(el('rate').value);
};
el('overlay').onchange = () => {
  if (ready) paint();
  else if (!video.seeking) showFrame(video, preview, samples, [], false);
};
for (const id of ['scrub', 'graphTime']) el(id).oninput = (event) => jump(+event.target.value);
el('expand').onclick = async () => {
  try {
    if (document.fullscreenElement) await document.exitFullscreen();
    else await el('player').requestFullscreen();
  } catch {
    message('이 브라우저에서는 전체 화면을 사용할 수 없습니다.');
  }
};
document.onfullscreenchange = () =>
  el('expand').setAttribute(
    'aria-label',
    document.fullscreenElement ? '전체 화면 종료' : '전체 화면',
  );
// 주소 표시줄이나 전체 화면 전환으로 재생 영역만 바뀌어도 안내선 위치를 다시 맞춘다.
new ResizeObserver(paint).observe(el('stage'));
window.addEventListener('resize', paint);
window.addEventListener('pagehide', release);
window.addEventListener('pageshow', (event) => {
  if (event.persisted) openClip();
});
openClip();
