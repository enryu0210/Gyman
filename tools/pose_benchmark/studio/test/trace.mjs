import { measurePose, findBottoms } from '../motion.js';
import { standingSeries } from '../measurements.js';
import { findIntervals } from '../intervals.js';

// 화면 비율과 좌우 반전은 달라도 같은 동작을 표현한다. 실제 사람의 평가 자료와 분리한다.
export function trace({
  aspect = 1,
  mirror = 1,
  move = () => ({}),
  times = [0.4, 0.6, 0.8, 1, 1.2],
} = {}) {
  const samples = [0, 0.2, ...times, 1.4, 1.6].map((t) => {
    const active = times.includes(t);
    const {
      inward = 0,
      tilt = 0,
      foot = 0,
      hide,
      swap = false,
      offset = 0,
      scale = 1,
    } = move(t, active);
    const depth = active ? 0.15 - Math.abs(t - 0.8) * 0.1 : 0;
    const points = Array(17).fill(null);
    for (const i of [0, 1]) {
      const sign = i ? -1 : 1;
      const point = (x, y) => [0.5 + (offset + sign * mirror * x * scale) / aspect, y, 0.95];
      points[5 + i] = point(0.12, 0.21 + depth);
      points[11 + i] = point(0.08, 0.44 + depth - sign * tilt);
      points[13 + i] = point((0.1 - inward) * (swap ? -1 : 1), 0.65 + depth * 0.5);
      points[15 + i] = point(0.1 + foot, 0.86);
    }
    if (hide) points[hide][2] = 0.2;
    return measurePose(t, points, aspect);
  });
  const scenes = findBottoms(samples);
  const references = standingSeries(samples, aspect);
  return { samples, scenes, references, ...findIntervals(samples, references, scenes, aspect) };
}
