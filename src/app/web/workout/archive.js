// 이미 압축된 영상은 재인코딩하지 않는다. ZIP 기본 저장 방식으로 원본을 보존한다.
export function filename(s) {
  const ext = s.file.name?.match(/\.(mp4|webm|mov|m4v|avi|mkv|3gp)$/i)?.[1] ||
    ({'video/webm':'webm','video/quicktime':'mov','video/mp4':'mp4'})[s.file.type.split(';')[0]] || 'video';
  return 'Gyman-' + String(s.number).padStart(2,'0') + '-' + s.exercise + '.' + ext;
}

// ZIP 열기 도구가 전송 오류를 감지할 수 있도록 파일별 CRC를 포함한다.
const lookup = Array.from({length:256},(_,i) => {
  for (let j=0;j<8;j++) i = (i>>>1) ^ (i&1 ? 0xedb88320 : 0);
  return i;
});

async function checksum(blob) {
  let value = -1;
  // 긴 세트도 파일 전체를 메모리에 복제하지 않도록 나누어 읽는다.
  const size = 2 ** 20;
  for (let offset=0;offset<blob.size;offset+=size) {
    const chunk = new Uint8Array(await blob.slice(offset,offset+size).arrayBuffer());
    for (let j=0;j<chunk.length;j++) value = lookup[(value^chunk[j])&255] ^ (value>>>8);
  }
  return (value^-1)>>>0;
}

export async function archive(sets, report, progress) {
  const files = [{name:'Gyman-report.txt',blob:report},
    ...sets.map(s => ({name:filename(s),blob:s.file}))];
  if (files.length > 65535 || files.reduce((n,f)=>n+f.blob.size,0) > 1024**3)
    throw new RangeError('1GB를 넘는 묶음은 세트별로 원본을 저장하세요.');
  const data = [], directory = [];
  let offset=0, length=0;
  for (const [i,{name,blob}] of files.entries()) {
    progress(i,files.length);
    const label = new TextEncoder().encode(name);
    const local = new DataView(new ArrayBuffer(30));
    local.setUint32(0,0x04034b50,true);
    local.setUint16(4,20,true);
    local.setUint16(12,33,true);
    local.setUint32(14,await checksum(blob),true);
    local.setUint32(18,blob.size,true);
    local.setUint32(22,blob.size,true);
    local.setUint16(26,label.length,true);
    data.push(local,label,blob);
    const central = new DataView(new ArrayBuffer(46));
    central.setUint32(0,0x02014b50,true);
    central.setUint16(4,20,true);
    new Uint8Array(central.buffer,6,26).set(new Uint8Array(local.buffer,4));
    central.setUint32(42,offset,true);
    directory.push(central,label);
    offset += 30 + label.length + blob.size;
    length += 46 + label.length;
  }
  const end = new DataView(new ArrayBuffer(22));
  end.setUint32(0,0x06054b50,true);
  end.setUint16(8,files.length,true);
  end.setUint16(10,files.length,true);
  end.setUint32(12,length,true);
  end.setUint32(16,offset,true);
  return new Blob([...data,...directory,end],{type:'application/zip'});
}
