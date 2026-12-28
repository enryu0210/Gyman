// 가림 처리한 영상과 공개 검증 사진을 격리 웹에서 사용한다. 브라우저도 가상 카메라로 제한한다.
const assert = require('node:assert/strict');
const { mkdir } = require('node:fs/promises');
const { join } = require('node:path');
const { chromium } = require('playwright-core');
const { prepare, sql, center } = require('./center_rehearsal.cjs');
const { mobileLogin } = require('./center_mobile.cjs');
const host = 'http://127.0.0.1:58300/';
const output = join(__dirname, '../../../tools/pose_benchmark/results/body-progress');
const button = (page, name) => page.getByRole('button', { name, exact: true });
const tap = (page, name) => button(page, name).click({ timeout: 8000 });
const snap = (page, name) => page.screenshot({ path: join(output, 'guide-' + name + '.png') });
const tree = (page) => page.locator('body').ariaSnapshot();
async function closeRegistration(page) {
  // 웹 접근성 모드에서 기본 뒤로 버튼의 이름은 툴팁 표시 여부에 따라 달라진다.
  await button(page, 'AI 자동 촬영').waitFor();
  await page.touchscreen.tap(28, 28);
  await button(page, '정면 사진 등록').or(button(page, '후면 사진 등록')).first().waitFor();
}

async function virtualCamera(page) {
  const field = await page.evaluateHandle(() => {
    const field = document.createElement('input');
    field.type = 'file';
    field.multiple = true;
    return field;
  });
  await field
    .asElement()
    .setInputFiles([
      ...['front5', 'side12', 'two', 'front5'].map((name) =>
        join(output, '../validation', name + '.mp4'),
      ),
      join(output, '../../data/000000050638.jpg'),
    ]);
  await page.evaluate(async (field) => {
    const sources = await Promise.all(
      [...field.files].map(async (file) => {
        if (file.type === 'image/jpeg') return createImageBitmap(file);
        const video = document.createElement('video');
        video.muted = video.playsInline = true;
        const url = URL.createObjectURL(file);
        try {
          await new Promise((resolve, reject) => {
            video.onerror = reject;
            video.onloadeddata = resolve;
            video.src = url;
          });
          await new Promise((resolve) => {
            video.onseeked = resolve;
            video.currentTime = 0.25;
          });
          return video;
        } finally {
          URL.revokeObjectURL(url);
        }
      }),
    );
    const original = window.gymanStartGuide;
    window.squat = sources[3];
    window.statuses = [];
    window.gymanStartGuide = async (id, host, view, update, ...options) => {
      window.statuses = [];
      const bytes = await original(id, host, view, (stage, elapsed) => {
        window.statuses.push([stage, elapsed, performance.now()]);
        update(stage, elapsed);
      }, ...options);
      const image = await createImageBitmap(new Blob([bytes], { type: 'image/jpeg' }));
      window.shots.push([image.width, image.height]);
      image.close();
      return bytes;
    };
    window.shots = [];
    window.tracks = [];
    window.mode = 'denied';
    Object.defineProperty(navigator.mediaDevices, 'getUserMedia', {
      value: async (constraints) => {
        if (constraints.audio !== false || !constraints.video) throw Error('카메라 설정');
        if (window.mode === 'denied') throw new DOMException('권한 거절', 'NotAllowedError');
        const canvas = document.createElement('canvas');
        const ctx = canvas.getContext('2d');
        canvas.width = 360;
        canvas.height = 576;
        const stream = canvas.captureStream(24);
        const track = stream.getVideoTracks()[0];
        window.tracks.push(track);
        const paint = () => {
          if (track.readyState !== 'live') return;
          const mode = window.mode;
          const index = { side: 1, two: 2, squat: 3, back: 4 };
          const input = sources[index[mode] ?? 0];
          const width = mode === 'back' ? input.width : mode === 'two' ? input.videoWidth : 360;
          const height = mode === 'back' ? input.height : mode === 'two' ? input.videoHeight : 576;
          if (canvas.width !== width || canvas.height !== height) {
            canvas.width = width;
            canvas.height = height;
          }
          // 이 표본은 30px부터 전신 신뢰도가 떨어져 구도 비교보다 재인식 안내가 우선한다.
          const dx = mode === 'shift' ? 24 : mode === 'moving' ? Math.round(Math.sin(performance.now() / 180) * 30) : 0;
          ctx.filter = 'none';
          ctx.fillStyle = 'black';
          ctx.fillRect(0, 0, width, height);
          if (mode === 'blur') ctx.filter = 'blur(10px)';
          if (mode === 'dim') ctx.filter = 'brightness(15%)';
          if (mode === 'back') ctx.drawImage(input, 0, 0);
          else if (mode !== 'blank')
            ctx.drawImage(
              input,
              mode === 'two' ? 0 : 180 - (mode === 'side' ? input.videoWidth / 2 : 480) + dx,
              mode === 'two' ? 0 : mode === 'cut' ? 205 : 48,
            );
          requestAnimationFrame(paint);
        };
        paint();
        if (window.mode === 'late')
          await new Promise((resolve) => {
            window.allow = resolve;
          });
        return stream;
      },
    });
  }, field);
}

async function main() {
  assert.equal(sql("SELECT to_regclass('center_ops.staff_access') IS NOT NULL;"), 't');
  await mkdir(output, { recursive: true });
  sql("INSERT INTO centers(id,name) VALUES ('" + center + "','가상 촬영 센터');");
  const { coach, member, profile } = await prepare(0);
  await member.call(
    'rpc/set_my_sensitive_consent',
    { p_agree: true, p_version: '2026-08-10', p_expected_revision: 0, p_expected_user: member.id },
    204,
  );
  await member.call(
    'rpc/set_my_photo_consent',
    { p_member: profile.id, p_agree: true, p_previous: null },
    204,
  );
  const rows = () =>
    coach.call('body_assessments?select=id,trainer_comment&member_id=eq.' + profile.id);
  const browser = await chromium.launch({
    channel: 'chrome',
    headless: true,
    args: ['--use-fake-device-for-media-stream', '--use-fake-ui-for-media-stream'],
  });
  let p;
  try {
    p = (await mobileLogin(browser, coach)).page;
    await button(p, '회원').waitFor();
    const url = host + '#/trainer/members/' + profile.id + '/body';
    await p.goto(url);
    await tap(p, '정면 사진 등록');
    await button(p, '촬영').waitFor();
    assert.doesNotMatch(await tree(p), /AI 자동 촬영/);
    // 준비된 가상 회원의 AI 동의만 변경한다. 철회는 회원 본인의 RPC로 별도 확인한다.
    sql("UPDATE member_profiles SET ai_consent=true WHERE id='" + profile.id + "';");
    await p.goBack();
    await button(p, '회원').waitFor();
    await p.goto(url);
    await tap(p, '정면 사진 등록');
    await button(p, 'AI 자동 촬영').waitFor({ timeout: 6000 });
    // 브라우저의 가상 장치 자체도 연결해 권한 요청과 실제 트랙 해제를 확인한다.
    await p.evaluate(() => {
      const open = navigator.mediaDevices.getUserMedia.bind(navigator.mediaDevices);
      navigator.mediaDevices.getUserMedia = async (options) => {
        window.device = await open(options);
        return window.device;
      };
    });
    await tap(p, 'AI 자동 촬영');
    await p.waitForFunction(() => window.device?.active, {}, { timeout: 8000 });
    assert.equal(await p.evaluate(() => window.device.getAudioTracks().length), 0);
    await p.waitForTimeout(1300);
    await tap(p, '자동 촬영 중단');
    await p.waitForFunction(() => !window.device.active, {}, { timeout: 2000 });
    console.log('Chrome 가상 장치 연결·오디오 트랙 없음·닫기 후 카메라 해제 확인');
    await virtualCamera(p);
    const mode = async (mode) =>
      p.evaluate((value) => {
        window.mode = value;
        window.statuses = [];
      }, mode);
    const stage = async (value, ms = 0) => {
      await p.waitForFunction(
        ([value, ms]) => window.statuses.some(([s, t]) => s === value && t >= ms),
        [value, ms],
        { timeout: 11000 },
      );
      console.log('촬영 상태 확인', value, ms);
    };
    const stopped = async () =>
      p.waitForFunction(() => window.tracks.every((t) => t.readyState === 'ended'), null, {
        timeout: 2000,
      });
    let uploads = 0;
    p.on('request', (q) => {
      if (q.method() === 'POST' && q.url().includes('storage/v1/object/body-photos/')) uploads++;
    });
    await snap(p, 'start');
    await tap(p, 'AI 자동 촬영');
    await stage('denied');
    await tap(p, '사진 등록으로 돌아가기');
    await mode('late');
    await tap(p, 'AI 자동 촬영');
    await p.waitForFunction(() => !!window.allow);
    await tap(p, '자동 촬영 중단');
    await p.evaluate(() => window.allow());
    await stopped();
    console.log('AI 미동의·카메라 거절·뒤늦은 권한 허용 시 닫기 확인');
    await mode('blank');
    await tap(p, 'AI 자동 촬영');
    await stage('dark');
    await mode('dim');
    await stage('dark');
    await mode('blur');
    await stage('blur');
    await p.waitForTimeout(2150);
    assert.equal(await p.evaluate(() => window.shots.length), 0);
    console.log('어두운 조명과 흐림 감지·촬영 보류 확인');
    await mode('two');
    await stage('multiple');
    await mode('cut');
    await stage('body');
    await p.waitForTimeout(2150);
    assert.equal(await p.evaluate(() => window.shots.length), 0);
    console.log('빈 화면·두 사람·다리 잘림 보류 확인');
    await mode('squat');
    await stage('steady');
    await p.evaluate(() => window.squat.play());
    await p.waitForFunction(() => window.squat.currentTime >= 2.6);
    await p.evaluate(() => window.squat.pause());
    assert.equal(await p.evaluate(() => window.shots.length), 0);
    const states = await p.evaluate(() => [...new Set(window.statuses.map(([s]) => s))]);
    assert.ok(states.some((s) => !['loading', 'steady'].includes(s)));
    console.log('실제 스쿼트 영상 동작 구간 촬영 보류 확인', states);
    await mode('still');
    await stage('steady', 600);
    await mode('moving');
    await stage('moving');
    await snap(p, 'moving');
    await p.waitForTimeout(2200);
    assert.equal(await p.evaluate(() => window.shots.length), 0);
    await mode('still');
    await stage('steady', 600);
    await snap(p, 'countdown');
    await button(p, '자동으로 다시 촬영').waitFor({ timeout: 9000 });
    await stopped();
    await snap(p, 'review');
    assert.deepEqual(await p.evaluate(() => window.shots), [[360, 576]]);
    assert.deepEqual(await rows(), []);
    assert.equal(uploads, 0);
    console.log('이동 감지·대기 초기화·2초 정지 후 한 장·저장 전 전송 0건 확인');
    await mode('blank');
    await tap(p, '자동으로 다시 촬영');
    await stage('dark');
    await p.evaluate(() => window.dispatchEvent(new Event('pagehide')));
    await stopped();
    await tap(p, '사진 등록으로 돌아가기');
    await tap(p, '비공개로 저장');
    await button(p, '정면 사진 등록').waitFor({ timeout: 10000 });
    assert.equal((await rows()).length, 1);
    assert.equal(uploads, 1);
    assert.deepEqual(await member.call('body_assessments?select=id'), []);
    console.log('화면 이탈 시 종료·다시 촬영 취소 후 기존 사진 한 장만 비공개 저장 확인');
    await tap(p, '정면 사진 등록');
    await button(p, 'AI 자동 촬영').waitFor();
    assert.match(await tree(p), /지난 사진 구도/);
    await mode('shift');
    await tap(p, 'AI 자동 촬영');
    await stage('left');
    await snap(p, 'align');
    await mode('still');
    await stage('steady', 400);
    await tap(p, '자동 촬영 중단');
    await stopped();
    await closeRegistration(p);
    assert.equal(uploads, 1);
    console.log('같은 방향의 이전 사진 구도 비교와 재정렬 후 카운트다운 확인');
    await tap(p, '후면');
    await tap(p, '후면 사진 등록');
    await mode('back');
    await tap(p, 'AI 자동 촬영');
    await stage('steady', 600);
    await button(p, '자동으로 다시 촬영').waitFor({ timeout: 8000 });
    await stopped();
    assert.equal(await p.evaluate(() => window.shots.length), 2);
    await tap(p, '촬영한 사진 버리기');
    await button(p, 'AI 자동 촬영').waitFor();
    await closeRegistration(p);
    assert.equal(uploads, 1);
    console.log('공개 검증 사진으로 후면 촬영·저장 없이 버리기 확인');
    await tap(p, '측면');
    await tap(p, '측면 사진 등록');
    await p.setViewportSize({ width: 320, height: 568 });
    await mode('blank');
    await tap(p, 'AI 자동 촬영');
    await stage('dark');
    await p.setViewportSize({ width: 844, height: 390 });
    await mode('side');
    await stage('steady', 500);
    await snap(p, 'wide');
    await p.setViewportSize({ width: 320, height: 568 });
    await stage('steady', 1100);
    await snap(p, 'side');
    await button(p, '자동으로 다시 촬영').waitFor({ timeout: 8000 });
    await stopped();
    assert.equal(await p.evaluate(() => window.shots.length), 3);
    await tap(p, '촬영한 사진 버리기');
    await button(p, 'AI 자동 촬영').waitFor();
    assert.equal(await button(p, '비공개로 저장').isDisabled(), true);
    await p.setViewportSize({ width: 390, height: 844 });
    await tap(p, 'AI 자동 촬영');
    await button(p, '자동으로 다시 촬영').waitFor({ timeout: 8000 });
    await mode('blank');
    await tap(p, '자동으로 다시 촬영');
    await stage('dark');
    const [{ photo_consent_changed_at: previous }] = await member.call(
      'member_profiles?select=photo_consent_changed_at&id=eq.' + profile.id,
    );
    await member.call(
      'rpc/set_my_photo_consent',
      { p_member: profile.id, p_agree: false, p_previous: previous },
      204,
    );
    await button(p, '사진 등록으로 돌아가기').waitFor({ timeout: 9500 });
    await stopped();
    assert.match(await tree(p), /촬영 권한/);
    await tap(p, '사진 등록으로 돌아가기');
    await p.getByRole('button', { name: /사진 새로고침/ }).waitFor({ timeout: 7000 });
    assert.doesNotMatch(await tree(p), /비공개로 저장|자동으로 다시 촬영/);
    assert.equal(uploads, 1);
    assert.equal((await rows()).length, 1);
    console.log(
      '화면 회전·측면 촬영·사진 버리기·촬영 중 동의 철회로 중단과 이전 미리보기 폐기 확인',
    );
  } catch (error) {
    if (p) {
      await snap(p, 'error');
      console.log((await tree(p)).slice(-640));
      console.log(await p.evaluate(() => window.statuses?.slice(-10)));
    }
    throw error;
  } finally {
    await browser.close();
  }
}
main().catch((error) => {
  console.error(error.message.slice(0, 330));
  process.exitCode = 1;
});
