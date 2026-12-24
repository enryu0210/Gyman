const { createCipheriv, createDecipheriv, randomBytes, createHash } = require('node:crypto');
const { writeFileSync, readFileSync } = require('node:fs');
const { join } = require('node:path');

// 시험별 키는 프로세스 안에만 둔다. DB, 파일, 접근 이력은 바꿔 끼울 수 없게 용도를 인증한다.
function createArchive(directory) {
  const key = randomBytes(32);
  const latest = new Map();
  function read(name, sealed) {
    const decrypt = createDecipheriv('aes-256-gcm', key, sealed.subarray(0, 12));
    decrypt.setAAD(Buffer.from(name));
    decrypt.setAuthTag(sealed.subarray(12, 28));
    return Buffer.concat([decrypt.update(sealed.subarray(28)), decrypt.final()]);
  }
  function save(name, bytes) {
    const iv = randomBytes(12);
    const cipher = createCipheriv('aes-256-gcm', key, iv);
    cipher.setAAD(Buffer.from(name));
    const body = Buffer.concat([cipher.update(bytes), cipher.final()]);
    const sealed = Buffer.concat([iv, cipher.getAuthTag(), body]);
    writeFileSync(join(directory, name), sealed, { flag: 'wx', mode: 0o600 });
    latest.set(name, digest(sealed));
  }
  function restore(name) {
    const file = readFileSync(join(directory, name));
    if (latest.get(name) !== digest(file)) throw new Error('보관본 누락 또는 변경');
    return read(name, file);
  }
  return { save, restore, read, clear: () => key.fill(0) };
}

function digest(data) {
  return createHash('sha256').update(data).digest('hex');
}

// 이전에 저장한 행이 사라지거나 바뀌면 중단한다. 롤백으로 생긴 일련번호 공백은 누락이 아니다.
function checkCoverage(before, after) {
  const byId = new Map(after.map((event) => [event.event_id, JSON.stringify(event)]));
  if (
    byId.size !== after.length ||
    before.some((row) => byId.get(row.event_id) !== JSON.stringify(row))
  ) {
    throw new Error('접근 이력 누락 또는 변경');
  }
}

module.exports = { createArchive, digest, checkCoverage };
