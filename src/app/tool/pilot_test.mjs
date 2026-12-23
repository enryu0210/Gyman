import { test } from 'node:test';
import assert from 'node:assert/strict';
import '../web/pilot/data.js';

const {create, dateAt, entry, parseTimes, decode, merge, summary, csv} = globalThis.PilotData;
const plan = () => create('2026-12-29', 2, '012345');
const dayOff = entry(0,0,[]);

test('담당자별 평균 대신 전체 수업과 정렬한 시간으로 경계값을 계산한다', () => {
  const week = plan();
  week.rows.fill(dayOff);
  week.rows[0] = entry(9,8,[59,61,20]);
  week.rows[7] = entry(1,0,[70]);
  assert.deepEqual(summary(week), {total:10,done:8,samples:4,median:60,saved:14,complete:true,meets:true});
  week.rows[7] = entry(1,0,[59.1]);
  assert.equal(summary(week).median,59.05);
  week.rows[0] = entry(9,7,[10,20]);
  assert.equal(summary(week).meets,false);
  week.rows[7] = null;
  assert.equal(summary(week).meets,null);
  assert.equal(dateAt(week.start,6),'2027-01-04');
});

test('휴무와 미입력을 구분하며 표본이 없으면 성공으로 보지 않는다', () => {
  const week = plan();
  week.rows.fill(dayOff);
  assert.equal(summary(week).meets,null);
  week.rows[0] = entry(1,1,[]);
  assert.equal(summary(week).median,null);
  assert.equal(summary(week).meets,null);
  week.rows[1] = null;
  const file = csv(week);
  assert.match(file,/2026-12-30,미입력,,,,/);
  assert.match(file,/2026-12-31,저장,0,0,0,/);
  assert.equal(file.trim().split('\n').length,15);
});

test('같은 번호의 백업만 합치고 중복과 다른 값의 덮어쓰기를 막는다', () => {
  const a = plan(), b = plan();
  a.rows[8] = entry(2,1,[45.7]);
  b.rows[0] = dayOff;
  const combined = merge(a,decode(JSON.stringify(b)));
  assert.equal(summary(combined).saved,2);
  assert.deepEqual(merge(combined,b),combined);
  b.rows[8] = entry(1,0,[]);
  assert.throws(()=>merge(a,b),/담당 2번 2일차/);
  assert.equal(a.rows[0],null);
  for (const other of [{start:'2026-12-28'},{count:3},{code:'999999'}]) {
    assert.throws(()=>merge(a,{...b,...other}),/일치/);
  }
});

test('잘못된 날짜와 비정상 시간, 백업 속 이름이나 수식은 저장 전에 거부한다', () => {
  assert.throws(()=>create('2026-02-29',1,'123456'));
  assert.throws(()=>create('2026-02-28',0,'123456'));
  assert.throws(()=>create('2026-02-28',1,'=12345'));
  assert.throws(()=>entry(2,3,[]));
  assert.throws(()=>entry(1,1,[10,20]));
  assert.throws(()=>entry(1,1,[0]));
  assert.throws(()=>entry(1,1,[Infinity]));
  for (const input of ['1e3','3,,5','=1+1','1.05','가상회원']) assert.throws(()=>parseTimes(input));
  assert.deepEqual(parseTimes('23, 44.6'),[23,44.6]);
  const week = plan();
  week.rows[1] = {...dayOff, name:'테스트'};
  assert.throws(()=>decode(JSON.stringify(week)));
  week.rows[1] = {...dayOff, total:'=1+1'};
  assert.throws(()=>decode(JSON.stringify(week)));
});
