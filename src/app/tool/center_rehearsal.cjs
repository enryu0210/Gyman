// 격리 서버에만 가상 센터 한 곳을 만든다. 가상 날짜와 연습용 초 단위 값은 현장 실측이 아니다.
const assert = require('node:assert/strict');
const {execFileSync} = require('node:child_process');
const {randomUUID} = require('node:crypto');
const {chromium} = require('playwright-core');
const {mobileCheck, collectWeek} = require('./center_mobile.cjs');
const {securityMobile} = require('./security_mobile.cjs');

const api = 'http://127.0.0.1:58321';
const anon = process.env.LOCAL_ANON_KEY;
const run = randomUUID().slice(0,8);
const password = randomUUID()+'aA9!';
const center = randomUUID();
const start = '2026-12-14';
const training = [
  [[40],[50],[55],[60],[65],[70],[]],
  [[35],[60],[],[75],[],[80],[]],
];

function sql(input) {
  // 입력은 고정된 시험문과 검증한 가상 UUID뿐이다. 쿼리 오류에 초대 정보가 섞이지 않도록 한다.
  try {
    return execFileSync('docker',['exec','-i','supabase_db_gyman-webcheck','psql',
      '-XqtA','-U','postgres','-v','ON_ERROR_STOP=1'],{input,encoding:'utf8',stdio:'pipe'}).trim();
  } catch {
    throw new Error('격리 DB 초기화 또는 대조 실패');
  }
}

async function request(path, token, body, expected = 200) {
  const response = await fetch(api+path, {
    method: body ? 'POST' : 'GET', redirect:'error',
    headers: {apikey:anon, authorization:'Bearer '+(token || anon),
      'Content-Type':'application/json', 'x-gyman-client':'center-1', Prefer:'return=representation'},
    body: body && JSON.stringify(body),
  });
  const data = response.status === 204 ? null : await response.json();
  if (response.status !== expected) {
    throw new Error(path.split('?')[0]+' 응답 '+response.status+' / '+String(data?.code || '확인 필요'));
  }
  return data;
}

async function account(key) {
  const email = 'rehearsal-'+run+'-'+key+'@example.com';
  const auth = await request('/auth/v1/signup',null,{email,password});
  const id = auth.user?.id;
  assert.match(id,/^[a-f0-9-]{36}$/);
  if (!auth.access_token) throw new Error('격리 서버 로그인 실패');
  const call = (path,body,expected) => request('/rest/v1/'+path,auth.access_token,body,expected);
  await call('rpc/accept_required_documents',{
    p_user:id,p_terms:'2026-12-17',p_privacy:'2026-12-24.center.3',
    p_terms_accepted:true,p_privacy_accepted:true,
  },204);
  return {call,id,email,password};
}

async function prepare(index) {
  const coach = await account('coach'+index);
  const member = await account('member'+index);
  sql("INSERT INTO trainer_profiles(user_id,name,center_id) VALUES ('"+coach.id+"','연습 지도자','"+center+"');"+
      "INSERT INTO trainer_working_hours(trainer_id,weekday,start_minute,end_minute) SELECT '"+coach.id+"',i,540,1080 FROM generate_series(1,7) i;");
  const name = index ? '연습하늘' : '연습한별';
  const [profile] = await coach.call('member_profiles',{
    name,center_id:center,offline_consent_confirmed_at:new Date().toISOString(),ai_consent:false,
  },201);
  assert.equal(profile.invite_code,null);
  const code = await coach.call('rpc/issue_member_invite',{p_member:profile.id,p_email:member.email});
  const connected = await member.call('rpc/claim_member_profile',{p_code:code});
  assert.equal(connected,profile.id);
  const [contract] = await coach.call('pt_contracts',{
    member_id:profile.id,trainer_id:coach.id,center_id:center,total_sessions:10,start_date:start,
  },201);
  return {coach,member,contract,profile};
}

async function recordWeek(person,index) {
  const {coach,member,contract,profile} = person;
  const rows = [];
  for (const [day,times] of training[index].entries()) {
    const date = new Date(start+'T10:00:00Z');
    date.setUTCDate(date.getUTCDate()+day);
    for (const seconds of times) {
      const scheduled = date.toISOString();
      const [lesson] = await coach.call('sessions',{
        contract_id:contract.id,scheduled_at:scheduled,status:'scheduled',
      },201);
      const result = await coach.call('rpc/save_session_record',{
        p_session_id:lesson.id,p_session:{scheduled_at:scheduled,status:'done'},
        p_record:{exercises:[{name:'가상 스쿼트',sets:[{weight:10,reps:5}]}]},
      });
      assert.equal(result.session.status,'done');
      // 저장 시각은 서버가 부여한다. 과거 7일 자료를 재현할 때만 격리 DB에서 날짜를 조정한다.
      assert.match(lesson.id,/^[a-f0-9-]{36}$/);
      sql("UPDATE sessions SET recorded_at=scheduled_at+interval '"+(seconds>70?'25':'1')+
          " hour' WHERE id='"+lesson.id+"' AND contract_id='"+contract.id+"';");
    }
    const records = await member.call('sessions?select=scheduled_at,recorded_at&contract_id=eq.'+contract.id);
    const taught = records.filter(row => row.scheduled_at.slice(0,10)===date.toISOString().slice(0,10));
    assert.equal(taught.length,times.length);
    rows.push({total:taught.length,done:taught.filter(row=>row.scheduled_at.slice(0,10)===row.recorded_at.slice(0,10)).length,times});
  }
  const visible = await coach.call('rpc/center_member_cards',{p_member:profile.id});
  assert.equal(visible.length,1);
  assert.equal(visible[0].name,profile.name);
  return rows;
}

async function main() {
  assert.ok(anon,'격리 서버 공개 키가 필요합니다.');
  assert.equal(sql("SELECT to_regclass('center_ops.staff_access') IS NOT NULL;"),'t');
  sql("INSERT INTO centers(id,name) VALUES ('"+center+"','격리 리허설');");
  const first = await prepare(0);
  const second = await prepare(1);
  const hidden = await second.coach.call('rpc/center_member_cards',{p_member:first.profile.id});
  assert.equal(hidden.length,0);
  const rows = [...await recordWeek(first,0),...await recordWeek(second,1)];
  assert.equal(sql("SELECT count(*) FROM center_ops.staff_access WHERE center_id='"+center+
    "' AND action='INSERT' AND resource='session_records' AND member_id IS NOT NULL;"),'10');
  console.log('가상 센터 1곳, 트레이너 2명, 초대로 가입한 회원 2명, 수업 10회 저장·회원 재조회와 담당자 분리 통과');
  const manager = await account('manager');
  sql("INSERT INTO admin_profiles(user_id,name,center_id) VALUES ('"+manager.id+"','가상 센터장','"+center+"');");
  const browser = await chromium.launch({channel:'chrome',headless:true});
  try {
    await securityMobile(browser,manager);
    await mobileCheck(browser,first.coach);
    await collectWeek(browser,start,rows);
  } finally {
    await browser.close();
  }
  // 가상 계정과 자료는 다른 연계 검증에 활용한 뒤 격리 프로젝트 종료 시 전부 폐기한다.
}

// 장면 공개 시험에서도 같은 격리 서버와 가상 가입 절차를 사용한다.
module.exports = {prepare, sql, center};
if (require.main === module) main().catch(error => {console.error(error.message.split('\n')[0].slice(0,150));process.exitCode=1;});
