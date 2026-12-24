// 모델마다 좌표계가 다르므로 원래 입력 화면을 기준으로 COCO 순서의 17개 점을 반환한다.
export function canvas(width, height) {
  // 웹 시제품은 화면 조작이 추론을 기다리지 않도록 같은 모델을 워커에서 실행한다.
  const frame =
    typeof document === 'undefined'
      ? new OffscreenCanvas(width, height)
      : document.createElement('canvas');
  frame.width = width;
  frame.height = height;
  return frame.getContext('2d', { willReadFrequently: true });
}

async function mediaPipe(name) {
  const { FilesetResolver, PoseLandmarker } = await import('/mp/vision_bundle.mjs');
  const wasm = await FilesetResolver.forVisionTasks('/mp/wasm');
  const detector = await PoseLandmarker.createFromOptions(wasm, {
    baseOptions: { modelAssetPath: '/assets/' + name + '.task', delegate: 'CPU' },
    runningMode: 'IMAGE',
    numPoses: 1,
    outputSegmentationMasks: false,
    minPoseDetectionConfidence: 0.5,
    minPosePresenceConfidence: 0.5,
  });
  const indices = [0, 2, 5, 7, 8, 11, 12, 13, 14, 15, 16, 23, 24, 25, 26, 27, 28];
  return {
    async video() {
      await detector.setOptions({ runningMode: 'VIDEO' });
    },
    async infer(frame, time) {
      const output = time == null ? detector.detect(frame) : detector.detectForVideo(frame, time);
      const points = output.landmarks[0];
      if (!points) return null;
      return indices.map((i) => [points[i].x, points[i].y, points[i].visibility]);
    },
  };
}

async function moveNet(name) {
  const { tf, loadGraphModel, setWasmPaths, setThreadsCount } = await import('/tf.js');
  setWasmPaths('/tfwasm/');
  setThreadsCount(1);
  await tf.setBackend('wasm');
  await tf.ready();
  const model = await loadGraphModel('/assets/' + name + '/model.json');
  const side = name === 'lightning' ? 192 : 256;
  const input = canvas(side, side);
  // MoveNet은 정사각형이므로 사람을 좌우로 늘리지 않고 검은 여백을 추가한다.
  input.fillRect(0, 0, side, side);
  return {
    async infer(frame) {
      const w = (side * frame.width) / frame.height;
      const pad = (side - w) / 2;
      input.drawImage(frame, pad, 0, w, side);
      const raw = tf.tidy(() => {
        const tensor = tf.expandDims(tf.browser.fromPixels(input.canvas));
        return model.execute(tensor).dataSync();
      });
      return Array.from({ length: 17 }, (_, i) => [
        (raw[3 * i + 1] * side - pad) / w,
        raw[3 * i],
        raw[3 * i + 2],
      ]);
    },
  };
}

async function rtmPose(name, threads) {
  // 앱과 독립 시제품의 루트가 달라도 같은 출처의 파일만 사용한다.
  const ort = await import('./ort/ort.wasm.min.mjs');
  ort.env.wasm.wasmPaths = new URL('./ort/', import.meta.url).href;
  ort.env.wasm.numThreads = threads;
  const session = await ort.InferenceSession.create(new URL('./assets/' + name + '.onnx', import.meta.url).href, {
    executionProviders: ['wasm'],
  });
  // 벤치마크가 이미지로 입력할 때만 캔버스를 만든다. 워커에서는 작은 RGBA 배열만 받는다.
  let input;
  const plane = 192 * 256;
  const rgb = new Float32Array(plane * 3);
  const tensor = new ort.Tensor('float32', rgb, [1, 3, 256, 192]);

  // OpenMMLab의 SimCC는 가로·세로 위치의 점수를 각각 내므로 최대 위치를 축 길이로 나눈다.
  function peak(output, i) {
    const size = output.dims[2];
    let best = 0;
    for (let j = 1; j < size; j++) {
      if (output.data[i * size + j] > output.data[i * size + best]) best = j;
    }
    return [best / size, output.data[i * size + best]];
  }
  return {
    async infer(frame) {
      input ??= canvas(192, 256);
      input.drawImage(frame, 0, 0, 192, 256);
      return this.inferPixels(input.getImageData(0, 0, 192, 256).data);
    },
    async inferPixels(pixels) {
      if (pixels.length !== plane * 4) throw Error('모델 입력 크기를 확인하세요.');
      for (let i = 0; i < plane; i++) {
        rgb[i] = (pixels[4 * i] - 123.675) / 58.395;
        rgb[plane + i] = (pixels[4 * i + 1] - 116.28) / 57.12;
        rgb[2 * plane + i] = (pixels[4 * i + 2] - 103.53) / 57.375;
      }
      const result = Object.values(await session.run({ [session.inputNames[0]]: tensor }));
      const horizontal = result.find((t) => t.dims[2] === 384);
      const vertical = result.find((t) => t.dims[2] === 512);
      if (!horizontal || !vertical) throw Error('SimCC 출력 크기를 확인하세요.');
      return Array.from({ length: 17 }, (_, i) => {
        const [x, sx] = peak(horizontal, i);
        const [y, sy] = peak(vertical, i);
        return [x, y, Math.min(sx, sy)];
      });
    },
  };
}

export async function createModel(name, threads = 1) {
  if (name.startsWith('rtm-')) return rtmPose(name, threads);
  if (['lightning', 'thunder'].includes(name)) return moveNet(name);
  return mediaPipe(name);
}
