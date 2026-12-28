import { createTracker } from './tracking.js';
import { waitFor } from './analysis.js';
import { visible } from './motion.js';

// 이전·이후 촬영의 차이를 판정하기 전에 한 장에서조차 좌표가 불안정하면 수치를 보류한다.
// 아래 기준은 정면 시제품용 보수적인 재촬영 조건이며 의학적인 기준이 아니다.
export function frontPoints(points, flipped, width, height) {
  if (!points || !flipped || width < 120 || height < 200) return null;
  const aspect = width / height;
  const joints = [5, 6, 11, 12, 13, 14, 15, 16];
  const average = [];
  for (const index of joints) {
    const p = points[index];
    const q = flipped[index % 2 ? index + 1 : index - 1];
    // 반전 좌표는 추적기가 원래 화면으로 돌렸다. 관절의 좌우 이름만 맞춘다.
    if (!visible(p) || !visible(q) || Math.min(p[2], q[2]) < 0.5) return null;
    if (Math.hypot((p[0] - q[0]) * aspect, p[1] - q[1]) > 0.035) return null;
    average[index] = [(p[0] + q[0]) / 2, (p[1] + q[1]) / 2, Math.min(1, p[2], q[2])];
  }
  // 측면과 후면은 좌우가 겹치거나 뒤집힐 수 있다. 무릎을 굽힌 자세도 제외한다.
  const gap = (index) => (average[index][0] - average[index + 1][0]) * aspect;
  if (gap(5) < 0.1 || gap(11) < 0.055) return null;
  for (const i of [5, 6]) {
    const [shoulder, hip, knee, ankle] = [i, i + 6, i + 8, i + 10].map((j) => average[j]);
    if (
      hip[1] - shoulder[1] < 0.13 ||
      knee[1] - hip[1] < 0.08 ||
      ankle[1] - knee[1] < 0.08 ||
      ankle[1] - shoulder[1] < 0.45 ||
      shoulder[1] < 0.08 ||
      ankle[1] > 0.99
    )
      return null;
  }
  return [average[5], average[6], average[11], average[12]];
}

// 확대 시 다른 사람을 잡거나 가림이 생기면 해당 추정 전체를 제외한다.
export function refineJoints(base, candidates, aspect) {
  const accepted = candidates.filter((set) => set && set.every(([x, y], i) =>
    Math.hypot((x - base[i][0]) * aspect, y - base[i][1]) <= 0.035));
  const result = base.map(([x, y, score], i) => {
    for (const set of accepted) {
      x += set[i][0];
      y += set[i][1];
      score = Math.min(score, set[i][2]);
    }
    return [x / (accepted.length + 1), y / (accepted.length + 1), score];
  });
  // 확대할 때 골반 전체가 같은 방향으로 밀릴 수 있어 중심과 폭은 원본에 고정한다.
  const center = (base[2][1] + base[3][1]) / 2;
  const offset = (result[2][1] - result[3][1]) / 2;
  for (const i of [2, 3]) {
    result[i][0] = base[i][0];
    result[i][1] = center + (i === 2 ? offset : -offset);
  }
  return result;
}

export async function analyzePhoto(image, signal) {
  const width = image.naturalWidth,
    height = image.naturalHeight;
  const worker = new Worker(new URL('./inference.js', import.meta.url), { type: 'module' });
  try {
    const track = createTracker(image, (pixels) =>
      waitFor(worker, 'message', signal, () =>
        worker.postMessage({ pixels, parallel: false }, [pixels.buffer]),
      ),
    );
    if (await track.hasPair()) return { status: 'multiple' };
    const result = await track.photo();
    const base = result && frontPoints(...result.initial, width, height);
    if (!base) return { status: 'retry' };
    const candidates = [];
    for (const scale of [0.8, 0.9]) {
      signal.throwIfAborted();
      candidates.push(frontPoints(...await result.zoom(scale), width, height));
    }
    return { status: 'ok', width, height, points: refineJoints(base, candidates, width / height) };
  } finally {
    worker.terminate();
  }
}
