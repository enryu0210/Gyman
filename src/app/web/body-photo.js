// 촬영 위치 등 원본 메타데이터를 서버에 남기지 않고 보이는 픽셀만 JPEG로 만든다.
window.gymanPhotoJpeg = async (bytes) => {
  const image = new Image();
  const url = URL.createObjectURL(new Blob([bytes]));
  try {
    image.src = url;
    await image.decode();
    const canvas = document.createElement('canvas');
    const scale = Math.min(1, 1600 / Math.max(image.naturalWidth, image.naturalHeight));
    canvas.width = Math.round(image.naturalWidth * scale);
    canvas.height = Math.round(image.naturalHeight * scale);
    const ctx = canvas.getContext('2d');
    ctx.fillStyle = 'white';
    ctx.fillRect(0, 0, canvas.width, canvas.height);
    ctx.drawImage(image, 0, 0, canvas.width, canvas.height);
    const result = await new Promise((resolve) => canvas.toBlob(resolve, 'image/jpeg', 0.86));
    if (!result || result.type !== 'image/jpeg') throw new Error('사진 변환 실패');
    return new Uint8Array(await result.arrayBuffer());
  } finally {
    URL.revokeObjectURL(url);
  }
};

// 별도 서버에 사진을 보내지 않는다. 격리판에 포함된 동일 출처의 모델만 불러온다.
(() => {
  const module = new URL('pose/photo.js', document.currentScript.src);
  const guide = new URL('pose/live-camera.js', document.currentScript.src);
  const cameras = new Map();
  window.gymanStopGuide = (id) => cameras.get(id)?.abort();
  window.gymanStartGuide = async (id, host, view, update, previous, quality, size) => {
    if (!window.gymanHasPose || cameras.size) throw Error('촬영 준비 상태를 확인하세요.');
    const job = new AbortController();
    cameras.set(id, job);
    // 모델을 읽는 도중 앱을 전환해도 나중에 카메라가 켜지지 않게 한다.
    const interrupt = () => {
      if (!job.signal.aborted) update('interrupted', 0);
      job.abort();
    };
    document.addEventListener(
      'visibilitychange',
      () => {
        if (document.hidden) interrupt();
      },
      { signal: job.signal },
    );
    window.addEventListener('pagehide', interrupt, { signal: job.signal });
    try {
      const { capturePhoto } = await import(guide.href);
      if (document.hidden) interrupt();
      job.signal.throwIfAborted();
      return await capturePhoto(host, view, update, job, interrupt, { previous, quality, size });
    } finally {
      job.abort();
      cameras.delete(id);
    }
  };
  const jobs = new Map();
  window.gymanStopPhoto = (id) => jobs.get(id)?.abort();
  window.gymanAnalyzePhoto = async (id, bytes) => {
    if (!window.gymanHasPose) throw Error('분석 모델을 확인하세요.');
    const job = new AbortController();
    jobs.set(id, job);
    const image = new Image();
    const url = URL.createObjectURL(new Blob([bytes], { type: 'image/jpeg' }));
    try {
      image.src = url;
      const [{ analyzePhoto }] = await Promise.all([import(module.href), image.decode()]);
      job.signal.throwIfAborted();
      return JSON.stringify(await analyzePhoto(image, job.signal));
    } finally {
      jobs.delete(id);
      URL.revokeObjectURL(url);
      image.removeAttribute('src');
    }
  };
})();
