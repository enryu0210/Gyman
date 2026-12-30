// 관절이 가려진 영상에서 수직 이동이 반전되는 장면만 찾는다.
// 막대나 신체 부위를 식별하지 않으므로 각도와 반복 횟수는 만들지 않는다.
const size = 96;

export function benchMotion(video) {
  const canvas = document.createElement('canvas');
  canvas.width = canvas.height = size;
  const ctx = canvas.getContext('2d', { willReadFrequently: true });
  let previous;
  return () => {
    if (!ctx) return null;
    ctx.drawImage(video.current ?? video, 0, 0, size, size);
    const pixels = ctx.getImageData(0, 0, size, size).data;
    const gray = new Uint8Array(size * size);
    for (let i = 0; i < gray.length; i++)
      gray[i] = (pixels[4*i] + 2*pixels[4*i+1] + pixels[4*i+2]) >> 2;
    const motion = previous ? verticalMotion(previous, gray) : 0;
    previous = gray;
    return motion;
  };
}

export function verticalMotion(before, after) {
  // 가로로 떨어진 여러 영역이 함께 움직여야 한 손의 흔들림을 거를 수 있다.
  const votes = [new Set(), new Set()];
  const counts = [0, 0];
  for (let x = 4; x <= 84; x += 8) {
    for (let y = 4; y <= 76; y += 8) {
      const error = (dy) => {
        let sum = 0;
        for (let row = 0; row < 7; row++) {
          const at = (y + row) * size + x;
          for (let j = at; j < at + 7; j++) sum += Math.abs(before[j] - after[j + dy * size]);
        }
        return sum;
      };
      const still = error(0);
      if (still < 350) continue;
      let best = still, shift = 0;
      for (let dy = Math.max(-18, -y); dy <= Math.min(18, size-y-7); dy++) {
        const cost = error(dy);
        if (cost < best) { best = cost; shift = dy; }
      }
      if (!shift || best > still * 0.6) continue;
      const direction = shift > 0 ? 1 : 0;
      votes[direction].add(x);
      counts[direction]++;
    }
  }
  const winner = counts[1] > counts[0] ? 1 : 0;
  // 화면 대부분이 같이 움직이면 카메라 이동 가능성이 높다.
  if (counts[winner] > 55) return null;
  if (votes[winner].size < 3 || counts[winner] < 2 * counts[1-winner] + 2) return 0;
  return winner ? 1 : -1;
}

export function motionCandidates(samples) {
  const upright = samples.filter(({points:p}) => [5,6].some((i) =>
    p?.[i]?.[2] >= 0.45 && p?.[i+6]?.[2] >= 0.45 && p[i+6][1]-p[i][1] > 0.13));
  if (upright.length > samples.length / 3) return [];
  const rows = [];
  let down = 0, up = 0, lastDown, previous;
  for (const {motion, t} of samples) {
    if (motion == null || t - previous > 0.26) down = up = 0;
    previous = t;
    if (motion === 1) {
      if (up || t - lastDown > 0.61) down = 0;
      up = 0;
      down++;
      lastDown = t;
    }
    if (motion !== -1 || down < 3) continue;
    if (t - lastDown > 1.21) { down = up = 0; continue; }
    if (++up < 2) continue;
    rows.push({
      kind: 'benchMotion', time: Math.round(1000 * lastDown),
      detail: '화면의 움직임이 아래에서 위로 바뀐 구간이에요.',
      guidance: '팔꿈치 각도와 실제 동작은 원본에서 확인해 주세요.',
      measured: null, draft: null,
    });
    down = up = 0;
  }
  if (rows.length) rows[0].trend = '움직임으로 고른 수동 검토 후보예요. 반복 횟수와 자세 판정은 보류했어요.';
  return rows;
}
