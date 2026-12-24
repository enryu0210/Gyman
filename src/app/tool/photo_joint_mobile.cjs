// 실제 사진 정답은 별도 COCO 시험에서 비교한다. 여기서는 가상 기준점으로 터치와 상태를 확인한다.
const assert = require('node:assert/strict');

async function checkJoints(p, requests, { snap, wait, tree, tap, button }) {
  const icon = (name) =>
    p
      .getByRole('button', { name: new RegExp(name) })
      .first()
      .click({ timeout: 6000 });
  const pause = () => p.waitForTimeout(480);
  await tap(p, '직접 표시 후 AI 비교');
  await p.mouse.move(2, 2);
  await wait(p, /기준점 표시/);
  await pause();
  const canvas = p.getByRole('img', { name: /관절 표시 사진/ });
  async function point(x, y) {
    const box = await canvas.boundingBox({ timeout: 3500 });
    const factor = Math.min(box.width / 300, box.height / 478);
    return {
      x: Math.round(box.x + box.width / 2 + (x - 0.5) * 300 * factor),
      y: Math.round(box.y + box.height / 2 + (y - 0.5) * 478 * factor),
    };
  }
  async function place(x, y) {
    const spot = await point(x, y);
    await p.touchscreen.tap(spot.x, spot.y);
    await p.waitForTimeout(170);
  }
  await snap(p, 'joint-blank');
  assert.equal(requests.length, 0);
  assert.equal(await button(p, 'AI와 비교').isDisabled(), true);
  await place(0.39, 0.29);
  await place(0.61, 0.29);
  await place(0.43, 0.56);
  await place(0.57, 0.56);
  await snap(p, 'joint-reference');
  assert.equal(requests.length, 0);
  assert.equal(await button(p, 'AI와 비교').isEnabled(), true);
  await icon('한 단계 취소');
  await pause();
  assert.equal(await button(p, 'AI와 비교').isDisabled(), true);
  await place(0.57, 0.56);
  await tap(p, 'AI와 비교');
  // 저사양 모바일 환경도 첫 실행 시 모델을 내려받고 초기화할 시간을 둔다.
  await wait(p, /먼저 찍은 기준점과 AI 차이/, 45000);
  await pause();
  assert.ok(requests.length > 0);
  const count = requests.length;
  const difference = async () => (await tree(p)).match(/평균\s*[0-9.]+px/)?.[0];
  const baseline = await difference();
  assert.ok(baseline);
  await snap(p, 'joint-result');
  await p.mouse.move(140, 650);
  await p.mouse.wheel(0, 280);
  await pause();
  await wait(p, /어깨선 각도 차이/);
  await snap(p, 'joint-errors');
  await tap(p, '관절 위치 수정');
  await wait(p, /수정 적용/);
  await pause();
  await tap(p, '오른 어깨');
  await place(0.38, 0.26);
  await place(0.79, 0.27);
  await pause();
  assert.equal(await button(p, '수정 적용').isDisabled(), true);
  await icon('한 단계 취소');
  await pause();
  assert.equal(await button(p, '수정 적용').isEnabled(), true);
  await icon('위로 1픽셀');
  await icon('사진 확대');
  await p.mouse.move(2, 2);
  await pause();
  await snap(p, 'joint-zoom');
  await p.setViewportSize({ width: 844, height: 390 });
  await pause();
  await snap(p, 'joint-landscape');
  await icon('사진 축소');
  await p.setViewportSize({ width: 320, height: 680 });
  await pause();
  await snap(p, 'joint-small');
  const beforeDrag = await p.screenshot();
  // 실제 터치 이벤트로 점을 끌어 본다. 마우스 자동화만으로는 확대 제스처와의 충돌을 찾기 어렵다.
  const cdp = await p.context().newCDPSession(p);
  const start = await point(0.38, 0.26);
  for (let i = 0; i <= 8; i++) {
    await cdp.send('Input.dispatchTouchEvent', {
      type: i === 0 ? 'touchStart' : 'touchMove',
      touchPoints: [{ x: start.x, y: start.y + i * 6, id: 1 }],
    });
    await p.waitForTimeout(32);
  }
  await cdp.send('Input.dispatchTouchEvent', { type: 'touchEnd', touchPoints: [] });
  await cdp.detach();
  await pause();
  await snap(p, 'joint-drag');
  assert.ok(!beforeDrag.equals(await p.screenshot()), '48픽셀 드래그로 점이 이동해야 합니다.');
  await tap(p, '수정 적용');
  await wait(p, /AI 원본으로 되돌리기/);
  await pause();
  await p.setViewportSize({ width: 390, height: 844 });
  await pause();
  assert.equal(await difference(), baseline);
  assert.equal(requests.length, count);
  await snap(p, 'joint-corrected');
  // 탭으로만 바꿨을 때는 약 26도다. 아래로 48픽셀 이동하면 약 12도가 된다.
  const correctedAngle = (await tree(p)).match(/어깨선 기울기\s+(\d+\.\d+)°/);
  assert.ok(
    correctedAngle && +correctedAngle[1] > 7 && +correctedAngle[1] < 18,
    '드래그 거리와 수정된 각도 확인',
  );
  await tap(p, 'AI 원본으로 되돌리기');
  await pause();
  assert.equal(await difference(), baseline);
  assert.doesNotMatch(await tree(p), /AI 원본으로 되돌리기/);
  await icon('참고선 닫기');
  await wait(p, /직접 표시 후 AI 비교/);
  console.log('직접 표시 전 추론 없음, 점 선택·확대·취소·수정·원본 복귀, 최초 비교값 고정 확인');
}
module.exports = { checkJoints };
