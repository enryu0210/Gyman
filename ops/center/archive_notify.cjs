// 수집기가 멈춰도 감지할 수 있도록 별도 스케줄러에서 한 번씩 실행한다.
const fs = require('node:fs');
const path = require('node:path');
const { check } = require('./archive_health.cjs');

async function notify(file, endpoint) {
  if (!file || !path.isAbsolute(file)) throw new Error('상태 경로 오류');
  const url = new URL(endpoint);
  // 평문은 로컬 시험 수신기에만 허용하고 다른 주소로의 리디렉션을 따르지 않는다.
  const local = url.protocol === 'http:' && url.hostname === '127.0.0.1';
  if ((!local && url.protocol !== 'https:') || url.username || url.password) {
    throw new Error('알림 주소 오류');
  }
  const receipt = file + '.notified';
  let previous = '';
  try {
    previous = fs.readFileSync(receipt, 'utf8');
  } catch (error) {
    if (error.code !== 'ENOENT') throw error;
  }
  const alert = check(file);
  const state = alert || '정상';
  if (state === previous || (!previous && !alert)) return alert;

  // 원본 이력, 경로, 예외와 인증 정보는 외부 수신처에 보내지 않는다.
  const text = alert ? 'Gyman 보관 경보 · ' + alert : 'Gyman 보관 복구 · 최근 대조 정상';
  const response = await fetch(url, {
    method: 'POST', redirect: 'error', signal: AbortSignal.timeout(5000),
    headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({ text }),
  });
  await response.body?.cancel();
  if (!response.ok) throw new Error('수신 실패');
  // 수신 확인 전에 상태를 바꾸면 다음 점검에서 실패한 알림이 누락된다.
  const temp = receipt + '.' + process.pid + '.tmp';
  fs.writeFileSync(temp, state, { flag: 'wx', mode: 0o600 });
  fs.renameSync(temp, receipt);
  return alert;
}

if (require.main === module) {
  notify(process.env.GYMAN_AUDIT_STATUS_FILE, process.env.GYMAN_AUDIT_WEBHOOK)
    .then((alert) => {
      if (alert) {
        console.error(alert);
        process.exitCode = 1;
      }
    })
    .catch(() => {
      console.error('보관 알림 실패 · 설정과 수신처를 확인하세요.');
      process.exitCode = 2;
    });
}
module.exports = { notify };
