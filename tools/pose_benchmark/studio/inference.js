import { createModel } from './models.js';

// 모델과 큰 연산 버퍼는 이 영상의 워커에만 두고 분석이 끝나면 함께 해제한다.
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
