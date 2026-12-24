// 기존 검증용 가림 처리 영상에서 뽑은 장면만 사용한다. 실제 회원 자료는 사용하지 않는다.
const assert = require('node:assert/strict');
const { randomUUID } = require('node:crypto');
const { execFileSync } = require('node:child_process');
const { readFile, mkdir, readdir } = require('node:fs/promises');
const { join } = require('node:path');
const { chromium } = require('playwright-core');
const { prepare, sql, center } = require('./center_rehearsal.cjs');
const { mobileLogin } = require('./center_mobile.cjs');
const api = 'http://127.0.0.1:58321';
const host = 'http://127.0.0.1:58300/';
const output = join(__dirname, '../../../tools/pose_benchmark/results/body-progress');
const anon = process.env.LOCAL_ANON_KEY;
const button = (page, name) => page.getByRole('button', { name, exact: true });
const tap = async (page, name) => button(page, name).click({ timeout: 6000 });
const snap = async (page, name) => page.screenshot({ path: join(output, name + '.png') });
const tree = async (page) => page.locator('body').ariaSnapshot();
const wait = async (page, pattern, timeout = 9000) => {
  const deadline = Date.now() + timeout;
  while (Date.now() < deadline) {
    if (pattern.test(await tree(page))) return;
    await page.waitForTimeout(220);
  }
  throw new Error('화면 확인 실패 ' + pattern);
};

async function photo() {
  await mkdir(output, { recursive: true });
  const folder = join(output, '../validation');
  const bin = join(folder, 'codec/imageio_ffmpeg/binaries');
  const file = join(output, 'sample.jpg');
  execFileSync(
    join(
      bin,
      (await readdir(bin)).find((f) => /^ffmpeg.*exe$/.test(f)),
    ),
    [
      '-loglevel',
      'error',
      '-y',
      '-ss',
      '0.25',
      '-i',
      join(folder, 'front5.mp4'),
      '-vf',
      'crop=300:478:330:0',
      '-frames:v',
      '1',
      file,
    ],
  );
  return file;
}
async function headers(account) {
  const res = await fetch(api + '/auth/v1/token?grant_type=password', {
    method: 'POST',
    headers: { apikey: anon, 'Content-Type': 'application/json' },
    body: JSON.stringify({ email: account.email, password: account.password }),
  });
  assert.equal(res.status, 200);
  return {
    authorization: 'Bearer ' + (await res.json()).access_token,
    apikey: anon,
    'x-gyman-client': 'center-1',
  };
}

async function main() {
  assert.ok(anon);
  assert.equal(sql("SELECT to_regclass('center_ops.staff_access') IS NOT NULL;"), 't');
  const file = await photo();
  const data = await readFile(file);
  sql("INSERT INTO centers(id,name) VALUES ('" + center + "','체형 사진 연습');");
  const { coach, member, profile } = await prepare(0);
  await member.call(
    'rpc/set_my_sensitive_consent',
    { p_agree: true, p_version: '2026-08-10', p_expected_revision: 0, p_expected_user: member.id },
    204,
  );
  const coachHeaders = await headers(coach);
  const memberHeaders = await headers(member);
  const preference = async (headers, body) => {
    const res = await fetch(api + '/rest/v1/member_profiles?id=eq.' + profile.id, {
      method: 'PATCH',
      headers: { ...headers, 'Content-Type': 'application/json' },
      body: JSON.stringify(body),
    });
    assert.equal(res.status, 204);
  };
  const bucket = api + '/storage/v1/object/body-photos/';
  const upload = (path) =>
    fetch(bucket + path, {
      method: 'POST',
      headers: { ...coachHeaders, 'Content-Type': 'image/jpeg' },
      body: data,
    });
  const check = () => coach.call('rpc/can_add_body_photo', { p_member: profile.id });
  const mine = () => member.call('body_assessments?select=id,trainer_comment');
  assert.equal(await check(), false);
  assert.equal((await upload(profile.id + '/' + randomUUID() + '/front.jpg')).ok, false);
  const browser = await chromium.launch({ channel: 'chrome', headless: true });
  let viewer,
    p,
    stage = '동의';
  try {
    viewer = (await mobileLogin(browser, member)).page;
    const memberModel = [];
    viewer.on('request', (request) => {
      if (new URL(request.url()).pathname.endsWith('.onnx')) memberModel.push(true);
    });
    await viewer.waitForFunction(() => location.hash.startsWith('#/member'));
    await viewer.goto(host + '#/member/records');
    await viewer.getByRole('button', { name: /체형 사진 비교/ }).click({ timeout: 8000 });
    await tap(viewer, '사진 촬영·보관 동의 안내');
    await tap(viewer, '동의하기');
    await wait(viewer, /보관 동의 철회/);
    assert.equal(await check(), true);
    // 트레이너의 대리 동의와 이전 화면에서 뒤늦게 도착한 변경을 모두 거절해야 한다.
    const stale = { p_member: profile.id, p_agree: false, p_previous: null };
    await coach.call('rpc/set_my_photo_consent', stale, 409);
    await member.call('rpc/set_my_photo_consent', stale, 409);
    console.log('미동의 업로드 차단과 본인 동의 확인');
    for (const days of [28, 55, 84]) {
      const id = randomUUID();
      const path = profile.id + '/' + id + '/front.jpg';
      const res = await upload(path);
      assert.equal(res.status, 200);
      await coach.call(
        'body_assessments',
        {
          id,
          member_id: profile.id,
          recorded_by: coach.id,
          photos: { front: path },
          assessed_at: new Date(Date.now() - 86400000 * days).toISOString(),
        },
        201,
      );
      const review = await fetch(api + '/rest/v1/body_assessments?id=eq.' + id, {
        method: 'PATCH',
        headers: { ...coachHeaders, 'Content-Type': 'application/json' },
        body: JSON.stringify({ trainer_comment: days + '일 전 연습용 사진입니다.' }),
      });
      assert.equal(review.status, 204);
    }
    assert.equal((await mine()).length, 3);
    stage = '트레이너 등록';
    const login = await mobileLogin(browser, coach);
    p = login.page;
    p.on('response', (r) => {
      if (r.status() >= 400)
        console.log(
          '요청 오류',
          new URL(r.url()).pathname.split('/').slice(0, 4).join('/'),
          r.status(),
        );
    });
    await button(p, '회원').waitFor();
    await p.goto(host + '#/trainer/members/' + profile.id + '/body');
    await tap(p, '정면 사진 등록');
    const chosen = p.waitForEvent('filechooser', { timeout: 9000 });
    await tap(p, '사진 선택');
    await (await chosen).setFiles(file);
    await tap(p, '비공개로 저장');
    await wait(p, /설명 작성 후 공개/);
    assert.equal((await mine()).length, 3);
    const [hidden] = await coach.call('body_assessments?select=photos&trainer_comment=is.null');
    const secret = await fetch(bucket + hidden.photos.front, { headers: memberHeaders });
    assert.equal(secret.ok, false);
    console.log('사진 선택·저장과 미검수 파일·기록 비공개 확인');
    stage = '정면 AI 시제품';
    assert.doesNotMatch(await tree(p), /기준 사진 AI 참고선/);
    await preference(coachHeaders, { ai_consent: true });
    await p.getByRole('button', { name: /사진 새로고침/ }).click();
    await wait(p, /기준 사진 AI 참고선/);
    const modelRequests = [];
    p.on('request', (request) => {
      if (new URL(request.url()).pathname.endsWith('.onnx')) modelRequests.push(true);
    });
    const poseButton = '기준 사진 AI 참고선';
    await require('./photo_joint_mobile.cjs').checkJoints(p, modelRequests, {
      snap,
      wait,
      tree,
      tap,
      button,
    });
    await tap(p, poseButton);
    await wait(p, /골반선 기울기/, 45000);
    assert.match(await tree(p), /어깨선 기울기/);
    assert.ok(modelRequests.length > 0);
    assert.equal((await coach.call('body_assessments?select=id&ai_result=not.is.null')).length, 0);
    assert.equal((await mine()).length, 3);
    for (const width of [390, 320]) {
      await p.setViewportSize({ width, height: width === 390 ? 844 : 680 });
      await p.waitForTimeout(400);
      await snap(p, 'ai-' + width);
    }
    await p.setViewportSize({ width: 390, height: 844 });
    await p.waitForTimeout(400);
    await tap(p, '관절 위치 수정');
    await wait(p, /수정 적용/);
    await p.getByRole('button', { name: /위로 1픽셀/ }).click();
    await p.mouse.move(2, 2);
    await p.waitForTimeout(650);
    await tap(p, '수정 적용');
    await wait(p, /AI 원본에서 옮긴 거리/);
    await p.mouse.move(135, 660);
    await p.mouse.wheel(0, 300);
    await p.waitForTimeout(420);
    assert.match(await tree(p), /오른 어깨[\s\S]{0,50}1\.0px/);
    assert.doesNotMatch(await tree(p), /먼저 찍은 기준점/);
    console.log('수정한 1픽셀을 보정량으로만 표시');
    await p.getByRole('button', { name: /참고선 닫기/ }).click();
    await wait(p, /기준 사진 AI 참고선/);
    // 이미 열어 둔 화면이라도 회원이 거부하면 모델을 다시 실행하지 않는다.
    const count = modelRequests.length;
    await preference(memberHeaders, { ai_consent_member_optout: true });
    await tap(p, poseButton);
    await wait(p, /동의 또는 담당 상태/);
    assert.equal(modelRequests.length, count);
    await p.getByRole('button', { name: /참고선 닫기/ }).click();
    await wait(p, /설명 작성 후 공개/);
    console.log('RTMPose-S 실제 분석, DB 미저장, 회원 AI 거부 시 재실행 차단 확인');
    stage = '공개 검수';
    await tap(p, '설명 작성 후 공개');
    await login.enter(
      p.getByRole('textbox', { name: /회원에게 전할 설명/ }),
      '같은 위치에서 촬영한 사진을 함께 살펴봐요.',
    );
    await tap(p, '회원에게 공개');
    await wait(p, /공개 설명 수정/);
    assert.equal((await mine()).length, 4);
    const stranger = await prepare(1);
    assert.equal((await stranger.member.call('body_assessments?select=id')).length, 0);
    assert.equal((await stranger.coach.call('body_assessments?select=id')).length, 0);
    assert.equal(
      (await fetch(bucket + hidden.photos.front, { headers: await headers(stranger.member) })).ok,
      false,
    );
    assert.equal((await fetch(bucket + hidden.photos.front, { headers: memberHeaders })).ok, true);
    console.log('본인 외 계정의 공개 사진과 설명 접근 차단 확인');
    await snap(p, 'approved');
    stage = '회원 비교';
    const refresh = (page) => page.getByRole('button', { name: /사진 새로고침/ }).click();
    await refresh(viewer);
    await wait(viewer, /같은 위치에서 촬영한/);
    assert.doesNotMatch(
      await tree(viewer),
      /기준점 표시|AI와 비교|관절 위치 수정|직접 표시 후 AI 비교/,
    );
    for (const [width, height, weeks, days] of [
      [390, 844, 4, 28],
      [320, 680, 8, 55],
      [844, 390, 12, 84],
    ]) {
      await viewer.setViewportSize({ width, height });
      await viewer.waitForTimeout(460);
      if (weeks !== 4) await tap(viewer, weeks + '주');
      await wait(viewer, new RegExp('간격\\s+' + days + '일'));
      const date = new Date(Date.now() + 9 * 3600000 - days * 86400000)
        .toISOString()
        .slice(0, 10)
        .replaceAll('-', '.');
      assert.ok((await tree(viewer)).split(date).length >= 3);
      if (width > height) {
        await viewer.mouse.move(430, 310);
        await viewer.mouse.wheel(0, 175);
      }
      await viewer.waitForTimeout(380);
      await snap(viewer, 'member-' + weeks);
      assert.doesNotMatch(await tree(viewer), /비공개|설명 작성 후 공개|사진 등록|다시 불러오기/);
      console.log(width + '×' + height + ' ' + weeks + '주 비교 ' + days + '일 간격');
    }
    await viewer.setViewportSize({ width: 390, height: 844 });
    await viewer.mouse.wheel(0, -450);
    await viewer.waitForTimeout(400);
    await tap(viewer, '측면');
    await wait(viewer, /공개된 측면 사진이 없/);
    await tap(viewer, '후면');
    await wait(viewer, /공개된 후면 사진이 없/);
    stage = '철회와 공개 취소';
    await tap(viewer, '사진 촬영·보관 동의 철회');
    await tap(viewer, '철회하기');
    await wait(viewer, /보관 동의 안내/);
    assert.equal(await check(), false);
    assert.equal((await upload(profile.id + '/' + randomUUID() + '/front.jpg')).ok, false);
    await member.call(
      'rpc/set_my_sensitive_consent',
      { p_agree: false, p_version: null, p_expected_revision: 1, p_expected_user: member.id },
      204,
    );
    await tap(p, '공개 취소');
    await tap(p, '공개 취소하기');
    await wait(p, /비공개/);
    assert.equal((await mine()).length, 3);
    assert.equal((await fetch(bucket + hidden.photos.front, { headers: memberHeaders })).ok, false);
    await refresh(viewer);
    await tap(viewer, '정면');
    await wait(viewer, /28일 전 연습용/);
    assert.doesNotMatch(await tree(viewer), /같은 위치에서 촬영한/);
    assert.deepEqual(memberModel, []);
    assert.doesNotMatch(
      await tree(viewer),
      /기준점 표시|AI와 비교|관절 위치 수정|직접 표시 후 AI 비교/,
    );
    console.log('방향 분리, 동의 철회 후 등록 차단, 공개 취소 후 원본 접근 차단 확인');
  } catch (e) {
    console.log(stage);
    for (const [page, name] of [
      [p, 'trainer'],
      [viewer, 'viewer'],
    ]) {
      if (!page) continue;
      await snap(page, 'error-' + name);
      console.log((await tree(page)).slice(-750));
    }
    throw e;
  } finally {
    await browser.close();
  }
}
main().catch((error) => {
  console.error(error.message.slice(0, 280));
  process.exitCode = 1;
});
