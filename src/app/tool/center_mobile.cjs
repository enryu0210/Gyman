const assert = require('node:assert/strict');
const host = 'http://127.0.0.1:58300/';

// 앱과 측정표를 각각 새 브라우저에서 열어 기존 사용자 세션과 격리한다.
async function mobilePage(browser) {
  const context = await browser.newContext({
    locale:'ko-KR',viewport:{width:390,height:844},isMobile:true,hasTouch:true,
  });
  const page = await context.newPage();
  // 콜드 스타트 때 웹 엔진과 접근성 트리가 준비되는 시간을 허용한다.
  page.setDefaultTimeout(25000);
  await page.route('**/*',route => {
    const url = new URL(route.request().url());
    if ([host,'http://127.0.0.1:58321/'].includes(url.origin+'/')) return route.continue();
    return route.abort();
  });
  return page;
}

async function mobileLogin(browser,account) {
  const page = await mobilePage(browser);
  await page.goto(host);
  // 시험 앱의 외부 자료 전송 대상에 다른 서버가 섞이면 중단한다.
  const policy = await page.locator('meta[http-equiv="Content-Security-Policy"]').getAttribute('content');
  assert.ok(policy.includes("default-src 'none'"));
  assert.equal(policy.split(';').map(rule=>rule.trim()).find(rule=>rule.startsWith('connect-src')),
    "connect-src 'self' blob: data: http://127.0.0.1:58321 ws://127.0.0.1:58321");
  const semantic = page.locator('flt-semantics-placeholder');
  await semantic.waitFor({state:'attached'});
  await semantic.evaluate(node=>node.click());
  const field = name => page.getByRole('textbox',{name,exact:true});
  // 초점이 잡히기 전에 다음 칸으로 이동하면 Flutter의 입력 내용이 늦게 반영될 수 있다.
  async function enter(input,value){
    await input.click();
    await input.evaluate(el=>new Promise(resolve=>{
      requestAnimationFrame(()=>requestAnimationFrame(()=>resolve()));
    }));
    await input.fill(value);
    await input.evaluate(el=>new Promise(resolve=>requestAnimationFrame(()=>resolve())));
    if(await input.inputValue()!==value) throw new Error('시험 입력값 확인 필요');
  }
  await enter(field('이메일'),account.email);
  await enter(field('비밀번호'),account.password);
  const login = page.waitForResponse(response =>
    response.url().includes('/auth/v1/token') && response.request().method()==='POST');
  const [reply] = await Promise.all([login, page.getByRole('button',{name:'로그인',exact:true}).click()]);
  assert.equal(reply.status(),200,'격리 서버 로그인 실패');
  return { page, enter };
}

async function mobileCheck(browser,account) {
  const { page, enter } = await mobileLogin(browser,account);
  console.log('모바일 로그인 응답 확인');
  await page.getByRole('button',{name:'회원',exact:true}).click();
  console.log('모바일 회원 메뉴 열기');
  await page.getByRole('button',{name:'회원 추가'}).click();
  console.log('모바일 등록 화면 열기');
  // 합성한 이름으로만 가입 전 동의 확인을 연습한다. 실제 회원을 초대하지 않는다.
  const submit = page.getByRole('button',{name:'추가',exact:true});
  assert.equal(await submit.isDisabled(),true);
  // 대화상자가 열릴 때의 자동 포커스와 겹치면 한글이 이전 필드에 입력될 수 있다.
  // 실제 사용 순서대로 각 입력란을 선택하고 표시된 값과 동의 전 버튼 상태를 확인한다.
  for (const [label,value] of [['이름 *','가상한글등록'],['운동 목적','연습 수업']]) {
    // 포커스가 생기면 접근성 이름에 예시 문구가 덧붙는다. 선택한 입력란에 직접 입력한다.
    const input = page.getByRole('textbox',{name:label});
    await enter(input,value);
    await input.press('Tab');
    assert.equal(await input.inputValue({timeout:5000}),value,label+' 입력값 확인');
  }
  assert.equal(await submit.isDisabled(),true,'동의 확인 전에 등록 버튼이 활성화됨');
  const consent = page.getByRole('checkbox',{name:/개인정보 수집/});
  await consent.click();
  await page.getByRole('checkbox',{name:/개인정보 수집/,checked:true}).waitFor({timeout:5000});
  console.log('이름·목적 입력과 동의 확인 완료');
  const saved = page.waitForResponse(response =>
    response.url().includes('/rest/v1/member_profiles') && response.request().method()==='POST');
  const [result] = await Promise.all([saved,submit.click({timeout:7000})]);
  assert.equal(result.status(),201);
  const cards = await account.call('rpc/center_member_cards',{p_member:null});
  assert.ok(cards.some(row=>row.name==='가상한글등록' && row.goal==='연습 수업' && !row.ai_consent));
  console.log('390px 모바일 브라우저 로그인, 동의 전 등록 차단, 한글 입력과 저장 후 재조회 통과');
  await page.close();
}

async function collectWeek(browser,start,rows) {
  const exports = [];
  for (const trainer of [0,1]) {
    const page = await mobilePage(browser);
    const field = id => page.locator('#'+id);
    await page.goto(host+'pilot/');
    await field('start').fill(start);
    await field('count').fill('2');
    await field('code').fill('031415');
    await field('begin').click();
    await field('trainer').selectOption(String(trainer));
    for (let day=0;day<7;day++) {
      const row = rows[trainer*7+day];
      await page.locator('#days button').nth(day).click();
      await field('total').fill(String(row.total));
      await field('done').fill(String(row.done));
      await field('times').fill(row.times.join(','));
      await field('save').click();
    }
    const [file] = await Promise.all([page.waitForEvent('download'),field('backup').click()]);
    exports.push(await file.path());
  }

  const page = await mobilePage(browser);
  page.on('dialog',dialog=>dialog.accept());
  await page.goto(host+'pilot/');
  for (const [i,file] of exports.entries()) {
    await page.locator('#file').setInputFiles(file);
    await page.waitForFunction(n=>document.getElementById('progress').value===n,(i+1)*7);
  }
  assert.equal(await page.locator('#rate').textContent(),'80%');
  assert.equal(await page.locator('#median').textContent(),'60초');
  assert.match(await page.locator('#verdict').textContent(),/달성/);
  console.log('가상 7일 14칸 합산 · 10회 중 당일 8회 · 입력 시간 예시 10건 중앙값 60초');
}
module.exports = {mobileLogin,mobileCheck,collectWeek};
