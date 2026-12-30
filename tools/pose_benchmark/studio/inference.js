import { createModel } from './models.js';

// 모델과 큰 연산 버퍼는 워커 안에만 두고, 세트 모드에서는 휴식 중 잠깐 재사용한다.
let model;

self.onmessage = async ({ data: { pixels, parallel } }) => {
  try {
    if (!model) model = await createModel('rtm-s', parallel ? 2 : 1);
    self.postMessage(pixels ? await model.inferPixels(pixels) : { ready: true });
  } catch {
    self.postMessage({
      error: pixels
        ? '이 장면을 분석할 수 없습니다. 영상을 다시 선택해 주세요.'
        : '모델을 시작하지 못했습니다. 로컬 서버와 브라우저 지원 여부를 확인해 주세요.',
    });
  }
};
