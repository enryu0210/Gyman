import { benchMotion } from './bench-motion.js';
import { findBottoms, lowestSample } from './motion.js';
import { createTracker } from './tracking.js';

export function pairProbe(index, count, pending) {
  if (pending) return pending;
  if (index === count - 2 || index % 8 === 0) return 'wide';
  return index % 8 === 4 ? 'inner' : null;
}

// 브라우저의 메타데이터, 디코딩, 워커 중 어느 한쪽도 무한 대기하지 않는다.
// 사용자가 영상을 바꾸면 대기 중인 이전 작업과 타이머도 같이 정리한다.
export function waitFor(target, type, signal, action) {
  signal.throwIfAborted();
  return new Promise((resolve, reject) => {
    const cleanup = () => {
      clearTimeout(timer);
      signal.removeEventListener('abort', abort);
      target.removeEventListener(type, done);
      target.removeEventListener('error', failed);
    };
    const fail = (error) => {
      cleanup();
      reject(error);
    };
    const abort = () => fail(signal.reason);
    const failed = () =>
      fail(
        new Error(
          target instanceof Worker
            ? '분석을 시작할 수 없습니다. 브라우저를 업데이트한 뒤 다시 열어 주세요.'
            : target.error?.code === 4 && target.src.startsWith('blob:')
              ? '이 영상을 읽을 수 없습니다. 브라우저가 선택한 파일을 재생하지 못했어요. 다른 브라우저로 열거나 재생 가능한 MP4로 저장해 다시 선택해 주세요.'
              : '이 영상을 읽을 수 없습니다. 재생 가능한 MP4 또는 WebM 파일을 선택해 주세요.',
        ),
      );
    const done = (event) => {
      cleanup();
      if (event.data?.error) reject(new Error(event.data.error));
      else resolve(event.data);
    };
    const timer = setTimeout(
      () => fail(new Error('응답 시간이 길어졌습니다. 영상을 다시 열어 주세요.')),
      30000,
    );
    target.addEventListener(type, done);
    target.addEventListener('error', failed);
    signal.addEventListener('abort', abort);
    try {
      action();
    } catch (e) {
      fail(e);
    }
  });
}

export async function loadVideo(video, url, signal) {
  await waitFor(video, 'loadeddata', signal, () => {
    video.src = url;
    video.load();
  });
  // 일부 브라우저에서 녹화한 WebM은 끝을 탐색해야 실제 길이가 정해진다.
  if (video.duration === Infinity) {
    await seek(video, Number.MAX_SAFE_INTEGER, signal);
    await seek(video, 0, signal);
  }
  if (!Number.isFinite(video.duration) || video.duration <= 0 || !video.videoWidth) {
    throw new Error(
      '영상 길이를 확인할 수 없습니다. 저장을 마친 동영상 파일로 다시 시도해 주세요.',
    );
  }
}

export async function seek(video, t, signal) {
  if (!video.seeking && Math.abs(video.currentTime - t) < 0.0001) return;
  await waitFor(video, 'seeked', signal, () => {
    video.currentTime = t;
  });
}

export async function analyze(video, signal, update, referenceTime, exercise = null, session = null) {
  const startWorker = () => new Worker(new URL('./inference.js', import.meta.url), { type: 'module' });
  // 세트 간 모델 초기화만 재사용한다. 추적 좌표와 기준 자세는 매번 새로 만든다.
  let worker = session?.worker ?? startWorker();
  if (session) {
    clearTimeout(session.timer);
    session.worker = null;
  }
  let reusable = false;
  const call = (data, transfer = []) =>
    waitFor(worker, 'message', signal, () => worker.postMessage(data, transfer));
  const frames = [];
  const scenes = [];
  // 캔버스 복사본은 색 변환으로 판정이 달라질 수 있어 원본을 두 요소로 번갈아 읽는다.
  const spare = session && video.src.startsWith('blob:') ? document.createElement('video') : null;
  const source = {videoWidth:video.videoWidth, videoHeight:video.videoHeight, current:video};
  let buffered = false;
  try {
    if (spare) {
      spare.muted = true;
      try {
        await loadVideo(spare, video.src, signal);
        buffered = true;
      } catch {
        // 동시 디코딩이 제한된 휴대폰은 기존 순차 처리로 돌아간다.
        signal.throwIfAborted();
      }
    }
    const track = createTracker(source, (pixels) => call({ pixels }, [pixels.buffer]));
    // 원본 영상은 재생 요소에 남겨 두고 한 번에 한 장의 추론만 기다린다.
    const movement = exercise === 'bench' ? benchMotion(source) : null;
    let nextSeek;
    const sample = async (t, anchor, nextTime) => {
      if (nextSeek) {
        buffered = await nextSeek;
        nextSeek = null;
        if (buffered) source.current = source.current === video ? spare : video;
      } else buffered = buffered && nextTime !== undefined;
      signal.throwIfAborted();
      if (!buffered) source.current = video;
      await seek(source.current, t, signal);
      if (buffered && nextTime !== undefined) {
        const next = source.current === video ? spare : video;
        nextSeek = seek(next, nextTime, signal).then(() => true, () => false);
      }
      if (!exercise) return track(t, anchor);
      const frame = await track.exerciseFrame(t, exercise);
      if (movement) frame.motion = movement();
      return frame;
    };
    const longClip = video.duration >= 60;
    const parallel =
      longClip &&
      self.crossOriginIsolated &&
      typeof SharedArrayBuffer !== 'undefined' &&
      navigator.hardwareConcurrency >= 4;
    try {
      await call({ parallel });
    } catch (error) {
      // 공유 메모리를 지원해도 중첩 워커가 제한될 수 있다. 초기화 실패 시에만 한 번 다시 시작한다.
      if (!parallel || signal.aborted) throw error;
      worker.terminate();
      worker = startWorker();
      await call({ parallel: false });
    }
    // 긴 영상에서도 같은 간격을 유지해야 짧은 움직임과 서기 기준을 놓치지 않는다.
    const count = Math.max(1, Math.ceil((video.duration - 0.05) * 5));
    const sampleTime = i => Math.max(0, Math.min((i * 4 + 1) / 20, video.duration - 0.001));
    let pending = null;
    for (let i = 0; i < count; i++) {
      const pose = await sample(sampleTime(i), undefined, i+1 < count ? sampleTime(i+1) : undefined);
      // 같은 구도를 다음 표본에서 재확인한다. 영상 끝의 두 표본도 반드시 검사한다.
      const probe = pairProbe(i, count, pending);
      if (probe !== null) {
        const next = await track.hasPair(probe === 'inner');
        if (pending && next)
          throw new Error(
            '두 사람이 함께 보이는 장면이 있어요. 한 사람만 보이게 다시 촬영하거나 영상을 잘라 주세요.',
          );
        pending = next ? probe : null;
      }
      frames.push(pose);
      update({ frames, pose, progress: (0.85 * (i + 1)) / count });
    }

    // 최저점 근처만 0.05초 간격으로 재검사한다.
    // 분석에 실패한 프레임을 최저점으로 교체하지 않는다.
    if (exercise) {
      reusable = true;
      return { samples: frames };
    }
    const candidates = findBottoms(frames);
    const refined = [];
    for (const [i, candidate] of candidates.entries()) {
      const nearby = [];
      // 긴 파일에서는 1차 표본 사이의 절반까지만 다시 읽어 휴대폰의 탐색 비용을 줄인다.
      const radius = longClip ? 2 : 3;
      for (let offset = -radius; offset <= radius; offset++) {
        const t = Math.round(candidate.t * 20 + offset) / 20;
        if (t < 0 || t >= video.duration) continue;
        const pose = offset === 0 ? candidate : await sample(t, candidate);
        nearby.push(pose);
        if (offset !== 0) refined.push(pose);
        update({
          frames,
          pose,
          progress:
            0.85 + (0.15 * (i + (offset + radius + 1) / (2 * radius + 1))) / candidates.length,
          refining: true,
        });
      }
      const best = lowestSample(nearby);
      // 정면에서는 굽힘 각도보다 골반 하강이 뚜렷하므로 같은 후보 주변의 높이로 비교한다.
      scenes.push(best && best.leg <= candidate.leg * 1.1 ? best : candidate);
    }
    const samples = [...frames, ...refined].sort((a, b) => a.t - b.t);
    // 사람이 고른 한 장은 같은 시각에서 대조한다. 추가 표본이 자동 구간을 바꾸지 않게 분리한다.
    let reference;
    if (Number.isFinite(referenceTime)) {
      const near = samples.reduce((a, b) =>
        Math.abs(a.t - referenceTime) < Math.abs(b.t - referenceTime) ? a : b,
      );
      reference =
        Math.abs(near.t - referenceTime) < 0.00001 ? near : await sample(referenceTime, near);
    }
    reusable = true;
    return { frames, samples, scenes, reference };
  } finally {
    if (spare) {
      spare.removeAttribute('src');
      spare.load();
    }
    if (session && reusable && !signal.aborted && !session.worker) {
      session.worker = worker;
      session.timer = setTimeout(() => {
        if (session.worker === worker) {
          worker.terminate();
          session.worker = null;
        }
      }, 180000);
    } else worker.terminate();
  }
}
