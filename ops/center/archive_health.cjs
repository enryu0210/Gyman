// 수집기가 종료된 경우에도 감지할 수 있도록 별도 프로세스에서 상태를 읽는다.
const fs = require('node:fs');
const path = require('node:path');

function publish(file, ok, now = Date.now()) {
  if (!path.isAbsolute(file)) throw new Error('절대 경로가 필요합니다.');
  // 부분 기록을 정상으로 오인하지 않도록 같은 디렉터리에서 교체한다.
  const temp = file + '.' + process.pid + '.tmp';
  fs.writeFileSync(temp, JSON.stringify({ ok, time: now }), { flag: 'wx', mode: 0o600 });
  fs.renameSync(temp, file);
}

function check(file, now = Date.now()) {
  try {
    if (!path.isAbsolute(file)) return '상태 경로 오류';
    const { ok, time } = JSON.parse(fs.readFileSync(file, 'utf8'));
    if (!Number.isSafeInteger(time) || time > now || typeof ok !== 'boolean') return '상태 형식 오류';
    if (!ok) return '접근 이력 보관 또는 대조 실패';
    // 읽기와 쓰기 각 90초, 반복 대기 60초에 여유 60초를 둔다.
    if (now - time >= 300000) return '접근 이력 수집 지연 또는 중단';
    return null;
  } catch {
    return '보관 상태 확인 불가';
  }
}

if (require.main === module) {
  const alert = check(process.env.GYMAN_AUDIT_STATUS_FILE);
  if (alert) {
    console.error(alert);
    process.exitCode = 1;
  } else {
    console.log('최근 접근 이력 대조 정상');
  }
}
module.exports = { publish, check };
