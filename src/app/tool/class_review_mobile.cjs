// 실제 센터·외부 모델 호출 없이 로컬 격리 앱과 공개 예시로 검수와 회수를 시험한다.
const assert = require('node:assert/strict');
const { chromium } = require('playwright-core');
const { readFile, mkdir } = require('node:fs/promises');
const { join } = require('node:path');
const { prepare, sql, center } = require('./center_rehearsal.cjs');
const { mobileLogin } = require('./center_mobile.cjs');
const api = 'http://127.0.0.1:58321';
const host = 'http://127.0.0.1:58300/';
const output = join(__dirname, '../../../tools/pose_benchmark/results/class-review');
const anon = process.env.LOCAL_ANON_KEY;
const button = (p, name) => p.getByRole('button', { name, exact: true });
const tap = async (p, name) => button(p, name).click({ timeout: 8000 });
const snap = (p, name) => p.screenshot({ path: join(output, name + '.png') });

async function sample() {
  assert.ok(anon);
  assert.equal(sql("SELECT to_regclass('center_ops.staff_access') IS NOT NULL;"), 't');
  sql("INSERT INTO centers(id,name) VALUES ('" + center + "','장면 검토 연습');");
  const person = await prepare(0);
  const { member, coach, profile, contract } = person;
  await member.call(
    'rpc/set_my_sensitive_consent',
    { p_agree: true, p_version: '2026-08-10', p_expected_revision: 0, p_expected_user: member.id },
    204,
  );
  const [session] = await coach.call(
    'sessions',
    { contract_id: contract.id, scheduled_at: '2026-12-14T10:00:00Z', status: 'scheduled' },
    201,
  );
  const response = await fetch(api + '/auth/v1/token?grant_type=password', {
    method: 'POST',
    headers: { apikey: anon, 'Content-Type': 'application/json' },
    body: JSON.stringify({ email: coach.email, password: coach.password }),
  });
  assert.equal(response.status, 200);
  const { access_token } = await response.json();
  const object = profile.id + '/studio.mp4';
  const body = await readFile(
    join(__dirname, '../../../tools/pose_benchmark/data/pose_squats.mp4'),
  );
  const upload = await fetch(api + '/storage/v1/object/class-videos/' + object, {
    method: 'POST',
    headers: { authorization: 'Bearer ' + access_token, apikey: anon, 'Content-Type': 'video/mp4' },
    body,
  });
  assert.equal(upload.status, 200);
  const [video] = await coach.call(
    'class_videos',
    {
      member_id: profile.id,
      uploaded_by: coach.id,
      storage_path: object,
      session_id: session.id,
      title: '연습용 스쿼트',
      duration_sec: 13,
      size_bytes: body.length,
    },
    201,
  );
  return { ...person, video };
}

async function main() {
  await mkdir(output, { recursive: true });
  const { member, profile, coach } = await sample();
  const browser = await chromium.launch({ channel: 'chrome', headless: true });
  let p,
    viewer,
    step = '로그인';
  try {
    const login = await mobileLogin(browser, coach);
    p = login.page;
    p.on('response', (res) => {
      if (res.status() >= 400)
        console.log(
          '요청 오류',
          new URL(res.url()).pathname.split('/').slice(0, 4).join('/'),
          res.status(),
        );
    });
    await button(p, '회원').waitFor();
    await p.goto(host + '#/trainer/members/' + profile.id);
    step = '수업 영상 열기';
    await p.waitForTimeout(1100);
    for (
      let i = 0;
      i < 14 && !(await p.getByRole('button', { name: /연습용 스쿼트/ }).count());
      i++
    ) {
      await p.mouse.move(200, 510);
      await p.mouse.wheel(0, 470);
      await p.waitForTimeout(200);
    }
    const row = p.getByRole('button', { name: /연습용 스쿼트/ });
    await row.waitFor({ timeout: 4000 });
    await p.waitForTimeout(420);
    const trash = await row.getByRole('button', { name: '삭제' }).boundingBox();
    await p.touchscreen.tap(115, trash.y + trash.height / 2);
    step = '스쿼트 분석';
    await tap(p, '운동 장면 찾기');
    await tap(p, '스쿼트 정면 · 무릎과 골반');
    await p
      .getByRole('button', { name: /스쿼트 최저점/ })
      .first()
      .waitFor({ timeout: 60000 });
    await p.waitForTimeout(450);
    await snap(p, 'candidates');
    await p
      .getByRole('button', { name: /스쿼트 최저점/ })
      .first()
      .click();
    // 분석을 보류한 예시 장면에는 자동 문구가 없어 직접 검토한 설명을 넣는다.
    await login.enter(
      p.getByRole('textbox', { name: /회원에게 전할 피드백/ }),
      '최저점 장면을 함께 확인해 보세요.',
    );
    step = '초안 저장';
    await tap(p, '초안 저장');
    await button(p, '검토 후 공개').waitFor({ timeout: 6000 });
    const mine = () => member.call('rpc/my_video_scenes', { p_offset: 0 });
    assert.equal((await mine()).length, 0);
    assert.equal((await member.call('class_videos?select=id')).length, 0);
    assert.equal((await member.call('class_video_marks?select=id')).length, 0);
    await p.waitForTimeout(1400);
    await snap(p, 'private-draft');
    step = '공개 전 확인';
    await tap(p, '검토 후 공개');
    await button(p, '승인하고 회원에게 공개').waitFor({ timeout: 10000 });
    await p.waitForTimeout(400);
    await snap(p, 'approve');
    await tap(p, '승인하고 회원에게 공개');
    await button(p, '공개 취소').waitFor({ timeout: 5000 });
    const shown = await mine();
    assert.equal(shown.length, 1);
    assert.ok(shown[0].jpeg.length > 1000);
    assert.equal(shown[0].lesson_at.startsWith('2026-12-14'), true);
    console.log('한 장 승인 확인');
    step = '회원 전용 화면';
    const forbidden = [];
    const second = await mobileLogin(browser, member);
    viewer = second.page;
    viewer.on('request', (req) => {
      if (
        /class-videos|class_videos|class_video_marks|class_video_publications|\.onnx/.test(
          new URL(req.url()).pathname,
        )
      )
        forbidden.push('원본 경로');
    });
    await viewer.waitForFunction(() => location.hash.startsWith('#/member'));
    await viewer.goto(host + '#/member/videos');
    const visible = viewer
      .getByRole('group', { name: new RegExp('2026-12-14.*' + shown[0].comment.slice(0, 5)) })
      .first();
    await visible.waitFor({ timeout: 9000 });
    await viewer.waitForTimeout(800);
    for (const [width, height] of [
      [320, 680],
      [844, 390],
      [390, 844],
    ]) {
      await viewer.setViewportSize({ width, height });
      await viewer.waitForTimeout(420);
      await snap(viewer, 'member-' + width);
      assert.ok(await viewer.evaluate(() => document.documentElement.scrollWidth <= innerWidth));
      assert.equal(await viewer.locator('video').count(), 0);
    }
    assert.deepEqual(forbidden, []);
    step = '공개 취소';
    await tap(p, '공개 취소');
    await button(p, '검토 후 공개').waitFor({ timeout: 6000 });
    assert.equal((await mine()).length, 0);
    const refresh = () => viewer.getByRole('button', {name:/^새로고침/}).click();
    await refresh();
    await viewer
      .getByRole('img', { name: '승인된 수업 장면' })
      .waitFor({ state: 'hidden', timeout: 6000 });
    await viewer.waitForTimeout(2200);
    assert.match(await viewer.locator('body').ariaSnapshot(), /아직 받은 장면/);
    await snap(viewer, 'withdrawn');
    await tap(p, '검토 후 공개');
    await tap(p, '승인하고 회원에게 공개');
    await button(p, '공개 취소').waitFor();
    step = '피드백 수정 후 비공개';
    await refresh();
    await visible.waitFor({timeout:6000});
    await tap(p, '수정');
    await login.enter(
      p.getByRole('textbox', { name: /회원에게 전할 피드백/ }),
      '검토 중인 새 피드백',
    );
    await tap(p, '초안 저장');
    await button(p, '검토 후 공개').waitFor({ timeout: 6000 });
    assert.equal((await mine()).length, 0);
    await refresh();
    await visible.waitFor({state:'hidden',timeout:6000});
    assert.deepEqual(forbidden,[]);
    assert.doesNotMatch(await viewer.locator('body').ariaSnapshot(), /새 피드백/);
    console.log('공개 후 수정하면 재승인 전까지 비공개 유지');
    console.log('회원 사진·문구 확인, 원본과 다른 장면 미요청, 취소 후 미노출');
  } catch (error) {
    console.log('단계', step, error.message.split('\n')[0].slice(0, 120));
    for (const [page, name] of [
      [p, 'trainer'],
      [viewer, 'member'],
    ]) {
      if (!page) continue;
      await snap(page, name + '-stop');
      console.log((await page.locator('body').ariaSnapshot()).slice(-720));
    }
    process.exitCode = 1;
  } finally {
    await browser.close();
  }
}
main().catch((error) => {
  console.error(error.message.split('\n')[0].slice(0, 130));
  process.exitCode = 1;
});
