// 원본 주소는 브라우저의 영상 요소에만 설정한다. 분석 좌표는 이 함수 밖에 보내지 않는다.
(() => {
  const poseEnabled = false;
  const jobs = new Map();
  const base = new URL('pose/', document.currentScript.src);
  window.gymanHasPose = poseEnabled;
  window.gymanStopReview = (id) => jobs.get(id)?.abort();

  function wait(video, event, action, signal) {
    signal.throwIfAborted();
    return new Promise((resolve, reject) => {
      const cleanup = () => {
        clearTimeout(timer);
        video.removeEventListener(event, done);
        video.removeEventListener('error', fail);
        signal.removeEventListener('abort', fail);
      };
      const done = () => {
        cleanup();
        resolve();
      };
      const fail = () => {
        cleanup();
        reject(Error('장면을 열 수 없습니다.'));
      };
      const timer = setTimeout(fail, 25000);
      video.addEventListener(event, done);
      video.addEventListener('error', fail);
      signal.addEventListener('abort', fail);
      try {
        action();
      } catch {
        fail();
      }
    });
  }

  function picture(video, maxSize) {
    const canvas = document.createElement('canvas');
    const ratio = Math.min(1, maxSize / Math.max(video.videoWidth, video.videoHeight));
    canvas.width = Math.round(video.videoWidth * ratio);
    canvas.height = Math.round(video.videoHeight * ratio);
    const ctx = canvas.getContext('2d');
    ctx.drawImage(video, 0, 0, canvas.width, canvas.height);
    // 캔버스에서 다시 인코딩해 소리, 나머지 프레임과 원본 파일의 메타데이터를 제외한다.
    for (const quality of [0.84, 0.68, 0.48, 0.32]) {
      const jpeg = canvas.toDataURL('image/jpeg', quality);
      if (jpeg.startsWith('data:image/jpeg;base64,') && jpeg.length < 218450)
        return jpeg.split(',')[1];
    }
    throw Error('장면 크기를 줄일 수 없습니다.');
  }

  async function frameAt(video, ms, signal, size) {
    if (ms < 0 || ms > 120000 || ms > video.duration * 1000 + 1)
      throw Error('영상 범위를 벗어났습니다.');
    const t = Math.min(ms / 1000, Math.max(0, video.duration - 0.001));
    if (video.seeking || Math.abs(video.currentTime - t) > 0.0001)
      await wait(
        video,
        'seeked',
        () => {
          video.currentTime = t;
        },
        signal,
      );
    signal.throwIfAborted();
    return picture(video, size);
  }

  async function candidates(video, signal, progress, mode) {
    const isSide = mode === -2;
    const lift = ({ [-3]: 'deadlift', [-4]: 'lunge', [-5]: 'bench' })[mode];
    if (!poseEnabled) throw Error('분석 모델을 준비해 주세요.');
    const module = (name) => import(new URL(name + '.js', base).href);
    const [{ analyze }, { standingSeries }, { findIntervals, advice }, { reviewSquats }, { annotate }] = await Promise.all(
      ['analysis', 'measurements', 'intervals', 'squat-review', 'squat-metrics'].map(module),
    );
    const { samples, scenes } = await analyze(video, signal, (s) =>
      progress(Math.floor(s.progress * 95)), undefined, Boolean(lift));
    const aspect = video.videoWidth / video.videoHeight;
    if (lift) {
      const { reviewLift } = await module('lift-review');
      const rows = reviewLift(lift, samples, aspect);
      for (const row of rows) row.thumb = await frameAt(video, row.time, signal, 192);
      return JSON.stringify(rows);
    }
    const references = isSide ? [] : standingSeries(samples, aspect);
    const { intervals, decisions } = isSide ? { decisions: [] }
      : findIntervals(samples, references, scenes, aspect);
    const unique = isSide
      ? scenes.map(({ t }, i) => ({ kind: 'bottom', time: Math.round(t * 1000),
          detail: '측면 · ' + (i + 1) + '번째 최저점' }))
      : reviewSquats(decisions, intervals, samples, advice);
    annotate(unique, scenes, aspect, new Map(samples.map((s, i) => [s.t, references[i]])),
      decisions, isSide);
    for (const row of unique) row.thumb = await frameAt(video, row.time, signal, 192);
    return JSON.stringify(unique);
  }

  window.gymanReview = async (id, url, ms, progress) => {
    const controller = new AbortController();
    jobs.set(id, controller);
    const signal = controller.signal;
    const video = document.createElement('video');
    video.muted = true;
    video.playsInline = true;
    video.crossOrigin = 'anonymous';
    video.preload = 'auto';
    try {
      await wait(
        video,
        'loadeddata',
        () => {
          video.src = url;
        },
        signal,
      );
      if (!Number.isFinite(video.duration) || video.duration > 120.5 || !video.videoWidth)
        throw Error('영상 길이를 확인해 주세요.');
      if (ms >= -5 && ms <= -1) return await candidates(video, signal, progress, ms);
      return await frameAt(video, ms, signal, 800);
    } catch (error) {
      if (error.message?.includes('두 사람이')) return 'multiple';
      throw Error('장면을 열 수 없습니다.');
    } finally {
      jobs.delete(id);
      video.removeAttribute('src');
      video.load();
    }
  };
})();
