import { test } from 'node:test';
import assert from 'node:assert/strict';
import { countLabel, summarize, compare, totals, report } from '../../../../src/app/web/workout/summary.js';
import { numericSets } from '../../../../src/app/web/workout/personal.js';
import { archive, filename } from '../../../../src/app/web/workout/archive.js';

test('한 반복에 겹친 두 표시를 운동 횟수로 더하지 않는다', () => {
  const result = summarize('front', [
    {rep:0,kind:'bottom',time:800,measured:-10},
    {rep:0,kind:'knees',time:500,draft:'무릎 방향 확인'},
    {rep:0,kind:'balance',time:900},
  ]);
  assert.equal(result.events,1);
  assert.equal(result.flags,2);
  assert.equal(result.measured,1);
  assert.equal(result.cue,'무릎 방향 확인');
  assert.equal(result.clips[0].time,500);
});

test('같은 종목과 방향의 직전 세트만 비교하고 수동 후보는 제외한다', () => {
  const make = (exercise,number,rows) => ({exercise,number,...summarize(exercise,rows)});
  const sets = [make('side',1,[{measured:4},{measured:8}]),make('front',2,[{measured:40}]),
    make('side',3,[{measured:7}]),make('side',4,[{measured:30,guidance:'가림'}])];
  assert.match(compare(sets,2),/1세트 대비 \+1%p/);
  assert.match(compare(sets,3),/비교 보류/);
  assert.equal(sets[3].center,null);
  assert.match(totals(sets),/측면 · 3세트/);
  assert.match(report(sets),/4세트/);
});

test('후보가 없으면 재촬영을 안내하고 편차 표시는 세 값부터 만든다', () => {
  assert.match(summarize('bench',[]).cue,/촬영/);
  assert.equal(summarize('lunge',[{measured:1},{measured:20}]).flags,0);
  assert.equal(summarize('lunge',[{measured:80},{measured:82},{measured:95}]).flags,1);
});

test('묶음 저장은 원래 파일명 대신 종목과 번호를 사용한다', async () => {
  const file = new Blob(['123456789'],{type:'video/webm'});
  const set = {number:1,exercise:'lunge',file};
  assert.equal(filename(set),'Gyman-01-lunge.webm');
  const zip = await archive([set],file,()=>{});
  const view = new DataView(await zip.arrayBuffer());
  assert.equal(view.getUint32(14,true),0xcbf43926);
  assert.equal(view.getUint16(view.byteLength-12,true),2);
  await assert.rejects(archive([{...set,file:{size:2**31,type:'video/mp4'}}],file,()=>{}),RangeError);
});

test('일지에는 영상과 장면별 좌표를 전송하지 않는다', () => {
  const row = {exercise:'front',events:1,measured:0,center:null,flags:0,manual:1};
  assert.deepEqual(numericSets([{...row,file:{},url:'blob:test',clips:[{}]}]),[row]);
});

test('같은 반복의 중복 측정은 최저점을 쓰고 수동 후보는 따로 센다',()=>{
  const summary=summarize('front',[
    {rep:0,kind:'knees',measured:23},{rep:0,kind:'bottom',measured:20},
    {rep:1,guidance:'수동 확인'}
  ]);
  assert.equal(summary.center,20);
  assert.equal(countLabel(summary),'측정된 반복 1회 · 판단 보류 1개');
});
