// 이번 리허설에서 새로 만든 가상 관리자만 사용한다. 브라우저 자료와 인증 번호는 저장하지 않는다.
const {createHmac} = require('node:crypto');
const {mobileLogin} = require('./center_mobile.cjs');

// 시험용 인증 앱이 표준 30초 구간의 6자리 번호를 계산한다. 다음 구간 직전에는 기다린다.
async function testCode(secret) {
  const bits = [...secret.replace(/=+$/,'')].map(c=>{
    const number = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ234567'.indexOf(c);
    if(number<0) throw new Error('격리 인증 형식 확인');
    return number.toString(2).padStart(5,'0');
  }).join('');
  const bytes = Buffer.from(bits.match(/.{8}/g).map(v=>parseInt(v,2)));
  if(Date.now()%30000>24000) await new Promise(done=>setTimeout(done,6100));
  const counter = Buffer.alloc(8);
  counter.writeBigUInt64BE(BigInt(Math.floor(Date.now()/30000)));
  const hash = createHmac('sha1',bytes).update(counter).digest();
  return String((hash.readUInt32BE(hash[19]&15)&0x7fffffff)%1000000).padStart(6,'0');
}

async function securityMobile(browser,manager) {
  let phase = '로그인';
  try {
    const {page,enter} = await mobileLogin(browser,manager);
    const button = name => page.getByRole('button',{name,exact:true});
    phase = '첫 등록 안내';
    const enroll = page.waitForResponse(r=>new URL(r.url()).pathname==='/auth/v1/factors' &&
      r.request().method()==='POST');
    const [response] = await Promise.all([enroll,button('등록용 QR 표시').click()]);
    phase = '등록 번호 입력';
    const data = await response.json();
    const input = page.getByRole('textbox',{name:'인증 번호 6자리'});
    await input.waitFor();
    await enter(input,await testCode(data.totp.secret));
    phase = '인증 후 대시보드';
    await button('인증하기').click();
    await page.getByText('관리자 대시보드',{exact:true}).waitFor();
    phase = '두 번째 기기 인증 요구';
    const second = await mobileLogin(browser,manager);
    await second.page.getByText('관리자 2단계 인증',{exact:true}).waitFor();
    if(await second.page.getByText('관리자 대시보드',{exact:true}).count()) throw new Error();
    phase = '보안 설정';
    // 미확인 표시가 있는 경우 접근성 이름에 알림 설명이 추가된다.
    await page.getByRole('button',{name:/^설정|미확인 보안 알림/}).first().click();
    phase = '기기 목록 열기';
    await page.getByRole('button',{name:/로그인 기기 및 보안 알림/}).first().click();
    phase = '다른 로그인 종료';
    await button('종료').click();
    const ended = page.waitForResponse(r=>r.url().includes('/rpc/end_other_login') &&
      r.request().method()==='POST');
    const refreshed = page.waitForResponse(r=>r.url().includes('/rpc/my_login_devices') &&
      r.request().method()==='POST');
    const [result, devices] = await Promise.all([ended,refreshed,button('로그아웃').click()]);
    if(await result.json()!==true) throw new Error();
    // 작은 화면에서는 브라우저가 기기명과 현재 기기 표시를 한 문장으로 읽는다.
    const remaining = await devices.json();
    if(remaining.length!==1 || !remaining[0].current || !remaining[0].verified) throw new Error();
    await button('종료').waitFor({state:'detached'});
    await page.getByText(/이 기기/).first().waitFor();
    console.log('390px 관리자 첫 등록, 2단계 인증, 재로그인 인증 요구, 다른 로그인 종료 통과');
  } catch {
    throw new Error('격리 관리자 화면 점검 필요 · '+phase);
  }
}

module.exports = {securityMobile};
