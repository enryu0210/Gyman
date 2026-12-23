// 개발용 웹 베타 또는 로컬 빌드만 연다. 별도 브라우저에서 가상 집계만 다룬다.
const {chromium} = require('playwright-core');
const assert = require('node:assert/strict');
const fs = require('node:fs/promises');

const published = 'https://enryu0210.github.io/Gyman/';
const base = new URL(process.argv[2] || published);
assert.ok(base.href === published || ['localhost','127.0.0.1'].includes(base.hostname));
assert.ok(base.pathname.endsWith('/'));

async function checkWeek(browser, width) {
  const page = await browser.newPage({viewport:{width,height:820},acceptDownloads:true});
  const field = id => page.locator('#' + id);
  const click = id => field(id).click();
  const text = id => field(id).textContent();
  const errors = [];
  const requests = [];

  // 느린 연결에서 초기화가 먼저 입력한 날짜와 번호를 덮은 사례를 재현한다.
  await page.route('**/pilot/pilot.js*', async route => {
    await new Promise(resolve => setTimeout(resolve,450));
    await route.continue();
  });
  page.on('pageerror', error => errors.push(error.message));
  page.on('dialog', dialog => dialog.accept());
  page.on('request', request => {
    if (['fetch','xhr','websocket','eventsource'].includes(request.resourceType())) {
      requests.push(request.url());
    }
  });
  await page.goto(new URL('support.html',base).href);
  await page.locator('a[href="pilot/"]').click();
  await field('start').fill('2026-12-29');
  await field('count').fill('2');
  await field('code').fill('012345');
  await click('begin');
  await field('total').fill('9');
  await field('done').fill('10');
  await click('save');
  assert.match(await text('status'),/당일 기록/);
  await field('done').fill('8');
  await click('timer');
  assert.ok(await field('save').isDisabled());
  await click('timer');
  assert.ok(Number(await field('times').inputValue()) > 0);
  await field('times').fill('30, 50, 70');
  await click('save');
  await page.reload();
  assert.match(await text('summary'),/진행 9회 중 당일 기록 8회/);

  async function download(id) {
    const [file] = await Promise.all([page.waitForEvent('download'), click(id)]);
    return fs.readFile(await file.path(),'utf8');
  }
  async function restore(value, result) {
    await field('file').setInputFiles({
      name:'test.json', mimeType:'application/json', buffer:Buffer.from(JSON.stringify(value)),
    });
    await page.waitForFunction(expected =>
      document.getElementById('fileStatus').textContent.includes(expected), result);
  }
  const backup = JSON.parse(await download('backup'));
  assert.equal(backup.start,'2026-12-29');
  assert.equal(backup.code,'012345');
  assert.equal(backup.rows[0].total,9);
  const all = {...backup,rows:Array.from({length:14},()=>({total:0,done:0,times:[]}))};
  await restore(all,'달라요');
  all.rows[0] = null;
  all.rows[7] = {total:1,done:0,times:[95]};
  await restore(all,'13칸');
  assert.equal(await text('rate'),'80%');
  assert.equal(await text('median'),'60초');
  assert.match(await text('verdict'),/달성/);
  await field('trainer').selectOption('1');
  assert.equal(await field('total').inputValue(),'1');
  const csv = await download('csv');
  assert.equal(csv.trim().split('\n').length,15);
  assert.ok(csv.includes('2027-01-04,저장,0,0,0,'));
  assert.ok(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth));
  await click('clear');
  await field('setup').waitFor();
  assert.equal(await page.evaluate(() => localStorage.getItem('gyman.center-pilot.v1')),null);
  await restore(backup,'1칸');
  assert.match(await text('summary'),/진행 9회 중/);
  assert.deepEqual(requests,[]);
  assert.deepEqual(errors,[]);
  await page.close();
  console.log(width+'px 측정표 검증 통과');
}

async function main() {
  const browser = await chromium.launch({channel:'chrome',headless:true});
  try {
    for (const width of [360,1180]) await checkWeek(browser,width);
    const page = await browser.newPage({viewport:{width:360,height:780}});
    await page.goto(new URL('pilot/',base).href);
    await page.getByText('현장 운영표').click();
    await page.waitForSelector('article');
    await page.evaluate(() => document.fonts.ready);
    assert.ok(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth));
    // 출력용 파일을 남기지 않고 Chrome이 만든 인쇄본의 쪽 수만 확인한다.
    const print = await page.pdf({format:'A4',preferCSSPageSize:true});
    assert.equal((print.toString('latin1').match(/\/Type\s*\/Page\b/g) || []).length,2);
    console.log('인쇄용 운영표 두 쪽 확인');
  } finally {
    await browser.close();
  }
}

main().catch(error => {
  console.error(error);
  process.exitCode = 1;
});
