import assert from 'node:assert/strict';

// 두 번의 터치로 만든 도형이다. 영상 속 사람의 실제 각도를 나타내지 않는다.
export async function markAngle(page) {
  const id = (key) => page.locator('#' + key);
  await page.locator('#landmarks summary').tap();
  await id('legName').selectOption('left');
  await id('viewName').selectOption('front');
  await page.waitForFunction(() => !document.querySelector('video').seeking);
  await id('freeze').tap();
  assert.equal(await id('evaluate').isEnabled(), false);
  const canvas = id('still');
  await canvas.waitFor({ state: 'visible' });
  const { width, height } = await canvas.boundingBox();
  const tap = (x, y) =>
    canvas.tap({ position: { x: Math.round(x * width), y: Math.round(y * height) } });
  // PNG 인코딩 결과는 브라우저마다 달라질 수 있어 화면에 그린 연두색 점의 면적을 비교한다.
  const markerArea = () =>
    canvas.evaluate((c) => {
      const pixels = c.getContext('2d').getImageData(0, 0, c.width, c.height).data;
      let count = 0;
      for (let i = 0; i < pixels.length; i += 4) {
        if (pixels[i] > 190 && pixels[i] < 225 && pixels[i + 1] > 240 && pixels[i + 2] < 16)
          count++;
      }
      return count;
    });
  const original = await markerArea();
  for (const x of [0.7, 0.6]) {
    await tap(0.3, 0.3);
    await tap(0.3, 0.5);
    await tap(x, 0.5);
    assert.ok((await markerArea()) > original + 20);
    await id('confirmPoints').tap();
    if (x === 0.7) {
      await page.waitForFunction(() =>
        document.getElementById('landmarkHint').textContent.includes('두 번째 사람'),
      );
      assert.equal(await markerArea(), original);
      assert.equal(await id('angleResult').isVisible(), false);
      assert.equal(await id('evaluate').isEnabled(), false);
    }
  }
  assert.equal(await canvas.isVisible(), false);
  assert.equal(await id('evaluate').isEnabled(), true);
  await page.locator('#landmarks summary').tap();
}
