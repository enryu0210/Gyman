// 재생 구간은 선택한 장면 전후 1.5초로 한정한다. 원본을 잘라 새 파일로 만들지 않는다.
export function playback(video, loop, speed) {
  let start = 0, end = 0, repeating = false;
  function setLoop(enabled) {
    repeating = enabled;
    loop.setAttribute('aria-pressed', String(enabled));
    loop.textContent = enabled ? '구간 반복 해제' : '구간 반복';
  }
  function restart() {
    video.currentTime = start;
    video.play().catch(() => video.pause());
  }
  function select(ms, autoplay = true) {
    start = Math.max(0,ms/1000-1.5);
    end = ms/1000+1.5;
    loop.disabled = false;
    setLoop(true);
    if (autoplay) restart();
    else video.currentTime = start;
  }
  video.ontimeupdate = () => {
    if (repeating && !video.paused && !video.seeking && video.currentTime >= end) restart();
  };
  video.onended = () => { if (repeating) restart(); };
  loop.onclick = () => { setLoop(!repeating); if (repeating) restart(); };
  speed.onclick = () => {
    video.playbackRate = video.playbackRate === 1 ? 0.5 : 1;
    speed.textContent = video.playbackRate + '배속';
  };
  function reset() {
    setLoop(false);
    loop.disabled = true;
    video.onloadedmetadata = video.onseeked = null;
    video.pause();
    video.removeAttribute('src');
    video.load();
    video.playbackRate = 1;
    speed.textContent = '1배속';
  }
  return { select, reset };
}
