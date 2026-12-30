import { measureForm } from './measurements.js';
import { jointAngle, visible } from './motion.js';

// 일관성은 정답 자세와의 거리가 아니다. 같은 구도의 최저점끼리만 비교한다.
const front = ['무릎 간격', '골반선', '어깨선', '상체', '몸통·골반', '발목 간격'];
const side = ['무릎', '고관절', '상체', '정강이', '깊이'];
const angle = (x, y) => Math.atan2(x, y) * 180 / Math.PI;
const strong = (p) => visible(p) && p[2] >= 0.45;

function frontal(frame, base, aspect) {
  if (!base || !frame.points || !strong(frame.points[5]) || !strong(frame.points[6])) return;
  const form = measureForm(frame.points, aspect, base);
  if ([form.spacing, form.shoulders, form.pelvis, form.torso].some((v) => !Number.isFinite(v))) return;
  const feet = (frame.points[15][0] - frame.points[16][0]) * aspect;
  const ankleChange = (feet / base.ankleSpan - 1) * 100;
  // 몸통 축과 골반선의 수직 관계만 추정한다. 허리뼈의 굽힘은 관절점에 없다.
  return [form.spacing, form.pelvis, form.shoulders, form.torso,
    form.torso - form.pelvis, ankleChange];
}

function lateral(frame, aspect, index) {
  const p = frame.points;
  if (!p || ![5, 6, 11, 12, index, index + 2, index + 4, index - 6].every((i) => strong(p[i]))) return;
  const [shoulder, hip, knee, ankle] = [index - 6, index, index + 2, index + 4].map((i) => p[i]);
  const dx = (a, b) => (a[0] - b[0]) * aspect;
  const length = Math.hypot(dx(shoulder, hip), shoulder[1] - hip[1]);
  // 정면에서 우연히 다리가 겹친 경우를 측면 분석에 섞지 않는다.
  if (length < 0.08 || Math.abs(dx(p[5], p[6])) > length * 0.45 ||
      Math.abs(dx(p[11], p[12])) > length * 0.35 ||
      hip[1] <= shoulder[1] || ankle[1] <= knee[1]) return;
  const bend = jointAngle(hip, knee, ankle, aspect);
  const flex = jointAngle(shoulder, hip, knee, aspect);
  if (bend == null || flex == null) return;
  const shin = Math.hypot(dx(knee, ankle), ankle[1] - knee[1]);
  return [bend, flex, angle(Math.abs(dx(shoulder, hip)), hip[1] - shoulder[1]),
    angle(Math.abs(dx(knee, ankle)), ankle[1] - knee[1]), 100 * (hip[1] - knee[1]) / shin];
}

function median(values) {
  const sorted = [...values].sort((a, b) => a - b);
  const mid = Math.floor(sorted.length / 2);
  return (sorted[mid] + sorted[sorted.length - 1 - mid]) / 2;
}

export function consistency(values, names, total) {
  const heading = '반복 일관성 · 최저점 ' + values.length + '/' + total + '개';
  if (values.length < 3) return { summary: heading + ' · 3개 미만으로 점수 보류', centers: [] };
  const centers = names.map((_, i) => median(values.map((v) => v[i])));
  const rates = centers.map((center, i) =>
    values.filter((v) => Math.abs(v[i] - center) <= 5).length / values.length);
  const overall = Math.round(100 * rates.reduce((a, b) => a + b, 0) / rates.length);
  const parts = names.map((name, i) => name + ' ' + Math.round(rates[i] * 100)).join(' · ');
  return { centers, summary: heading + '\n종합 ' + overall + '/100 · ' + parts +
    '\n중앙값 ±5° 또는 ±5%p 이내 비율이에요. 올바른 자세인지 판단하는 점수는 아니에요.' };
}

export function annotate(rows, scenes, aspect, references, decisions, isSide) {
  if (!rows.length) return;
  const names = isSide ? side : front;
  let values;
  if (isSide) {
    // 한 세트에서 좌우 관절을 바꿔 가며 비교하면 가림이 동작 변화처럼 보인다.
    const tracks = [11, 12].map((index) => scenes.map((s) => lateral(s, aspect, index)));
    values = tracks.sort((a, b) => b.filter(Boolean).length - a.filter(Boolean).length)[0];
  } else {
    values = scenes.map((s, i) => decisions[i]?.issue ? null : frontal(s, references.get(s.t), aspect));
  }
  const { centers, summary } = consistency(values.filter(Boolean), names, scenes.length);
  rows[0].trend = [summary, rows[0].trend].filter(Boolean).join('\n');
  scenes.forEach((scene, i) => {
    // 인접한 반복의 경고가 더 가까워도 최저점 수치는 해당 반복에만 연결한다.
    const candidates = isSide || rows[0].rep == null ? rows : rows.filter(row => row.rep === i);
    if (!candidates.length) return;
    const row = candidates.reduce((a, b) => Math.abs(a.time - scene.t * 1000) <=
      Math.abs(b.time - scene.t * 1000) ? a : b);
    const v = values[i];
    if (!v) {
      if (isSide) row.guidance = '측면에서 어깨부터 발목까지 선명하게 보여 주세요.';
      else if (!row.guidance) row.detail += '\n추가 지표 보류';
      return;
    }
    // 회원 기준은 정면에서 서기 대비 무릎 폭 변화, 측면에서 정강이 대비 깊이를 쓴다.
    row.measured = Math.round(isSide ? v[4] : v[0]);
    const readings = names.map((name, j) => {
      const unit = (isSide ? j === 4 : j === 0 || j === 5) ? '%' : '°';
      const changed = Math.abs(v[j] - centers[j]) > 5;
      return name + ' ' + Math.round(v[j]) + unit + (changed ? ' (편차)' : '');
    });
    row.detail += '\n최저점 측정 · ' + readings.join(' · ');
    if (!isSide) row.detail += '\n간격은 서 있을 때 대비 변화예요.';
    if (isSide) {
      row.detail += '\n깊이 +는 골반이 무릎보다 아래, −는 위예요. 정강이 길이가 기준이에요.';
      // 관절 중심은 경기 심판이 보는 해부학적 표면과 다르므로 경계값은 보류한다.
      row.depthStatus = Math.abs(v[4]) <= 5 ? 'uncertain' : v[4] > 5 ? 'below' : 'above';
      row.target = Math.abs(v[4]) <= 5 ? '측면 깊이 기준 보류 · 무릎 높이 부근'
        : v[4] > 5 ? '측면 깊이 기준 충족 · 골반 중심이 무릎보다 아래'
          : '측면 깊이 기준 미충족 · 골반 중심이 무릎보다 위';
      row.draft = '가장 낮은 지점에서 상체 기울기와 골반 높이를 함께 확인해 보세요.';
    }
  });
}
