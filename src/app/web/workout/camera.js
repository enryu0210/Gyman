// 미리보기는 구도 확인 전용이다. 녹화가 끝나기 전에는 모델을 호출하지 않는다.
export function camera({ video, toggle, title, complete, cancel }) {
  let stream, recorder, timeout, version = 0;
  function close() {
    version++;
    clearTimeout(timeout);
    if (recorder?.state === 'recording') recorder.stop();
    recorder = null;
    stream?.getTracks().forEach(track => track.stop());
    stream = null;
    video.srcObject = null;
  }
  async function open() {
    const current = ++version;
    try {
      const source = await navigator.mediaDevices.getUserMedia({
        video: {facingMode: {ideal:'environment'},width:{ideal:1280},height:{ideal:720}},
        audio:false,
      });
      if (version !== current) {
        source.getTracks().forEach(track => track.stop());
        return;
      }
      stream = video.srcObject = source;
      title.textContent = '구도를 확인하세요';
      toggle.disabled = false;
      toggle.textContent = '촬영 시작';
      toggle.onclick = () => {
        try {
          if (recorder?.state === 'recording') {
            toggle.disabled = true;
            recorder.stop();
            return;
          }
          const chunks = [];
          const options = {videoBitsPerSecond: 4000000};
          if (MediaRecorder.isTypeSupported('video/mp4')) options.mimeType = 'video/mp4';
          recorder = new MediaRecorder(source, options);
          recorder.ondataavailable = e => { if (e.data.size) chunks.push(e.data); };
          recorder.onerror = () => { if (version === current) cancel('녹화하지 못했어요. 카메라를 확인하세요.'); };
          recorder.onstop = () => {
            if (current !== version) return;
            const blob = new Blob(chunks, {type: recorder.mimeType});
            close();
            complete(blob);
          };
          recorder.start(1000);
          title.textContent = '촬영 중 · 2분 이내 자동 종료';
          toggle.textContent = '촬영 종료 · 분석 시작';
          timeout = setTimeout(() => {
            if (recorder?.state === 'recording') recorder.stop();
          }, 119000);
        } catch { cancel('녹화를 시작할 수 없어요. 촬영한 영상을 선택해 주세요.'); }
      };
    } catch {
      if (current === version) cancel('카메라 권한을 확인하거나 촬영한 영상을 선택하세요.');
    }
  }
  return {open,close};
}
