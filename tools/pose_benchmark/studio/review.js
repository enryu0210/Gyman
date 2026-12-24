import { measureForm, standingAt, standingSeries } from './measurements.js';
import { sampleIndex } from './motion.js';
import { setTrend } from './trends.js';
import { createFlags } from './flags.js';

const el = (id) => document.getElementById(id);
const methods = {
  angles:
    '무릎은 골반–무릎–발목, 고관절은 어깨–골반–무릎의 안쪽 각도예요. 좌우는 모델이 추정한 사람 기준이에요. 굽힘을 보려면 옆에서 찍어 주세요.',
  knees:
    '한쪽 발목에서 같은 쪽 무릎까지의 가로 거리가 서 있을 때보다 얼마나 변했는지 봐요. 서 있을 때 양쪽 골반부터 발목까지의 세로 길이 평균이 100%예요. 무릎 간격은 서 있을 때의 양 무릎 사이 가로 폭과 비교해요. 정면에서 확인해 주세요.',
  torso:
    '양쪽 골반의 중점에서 양쪽 어깨의 중점으로 선을 그어 화면 수직선과 비교해요. 측면에서 촬영하면 상체가 숙여지는 움직임을 보기 쉬워요.',
  balance:
    '양쪽 어깨를 이은 선과 양쪽 골반을 이은 선을 각각 화면 수평선과 비교해요. 영상에서 높게 보이는 쪽을 표시해요. 정면에서 촬영해야 좌우를 비교하기 쉬워요.',
};
const degrees = (n) => (n == null ? '—' : Math.round(Math.abs(n)) + '°');
const direction = (n) =>
  n == null ? '측정 어려움' : Math.abs(n) < 0.5 ? '수직' : n > 0 ? '화면 오른쪽' : '화면 왼쪽';
const highSide = (n) =>
  n == null
    ? '좌우 확인 어려움'
    : Math.abs(n) < 0.5
      ? '수평'
      : n > 0
        ? '화면 오른쪽이 높음'
        : '화면 왼쪽이 높음';
const tag = (n) =>
  n == null
    ? '—'
    : (Math.round(Math.abs(n)) === 0 ? '' : n > 0 ? '→ ' : '← ') + Math.round(Math.abs(n)) + '%';

function describe(mode, form, base) {
  const { left = {}, right = {}, torso, shoulders, pelvis, spacing } = form ?? {};
  let message;
  if (mode === 'knees') {
    if (!base) message = '두 다리를 펴고 선 기준 장면이 필요해요.';
    else if (spacing == null) message = '무릎 간격은 두 발이 보이는 정면 영상에서 비교해 주세요.';
    else {
      const amount = Math.round(Math.abs(spacing));
      message =
        (amount
          ? '무릎 간격 ' + amount + '% ' + (spacing > 0 ? '넓어짐' : '좁아짐')
          : '무릎 간격 변화 0%') + ' · 화살표는 화면 방향';
    }
    return [
      ['왼쪽 무릎', tag(left.travel), '다리 길이 대비'],
      ['오른쪽 무릎', tag(right.travel), '다리 길이 대비'],
      message,
    ];
  }
  if (mode === 'torso') {
    const before = base?.torso;
    const change =
      torso == null || before == null
        ? null
        : Math.round(Math.abs(torso)) - Math.round(Math.abs(before));
    message =
      change == null
        ? '서 있는 장면이 있어야 기울기 변화를 비교해요.'
        : change === 0
          ? '서 있을 때와 수직선에서 같은 각도예요.'
          : '서 있을 때보다 ' +
            Math.abs(change) +
            '° ' +
            (change > 0 ? '더 기울었어요.' : '수직에 가까워요.');
    return [
      ['현재 기울기', degrees(torso), direction(torso)],
      ['서 있을 때', degrees(before), before == null ? '기준 없음' : direction(before)],
      message,
    ];
  }
  if (mode === 'balance') {
    message =
      shoulders == null || pelvis == null
        ? '좌우가 겹치면 기울기를 읽기 어려워요. 정면에서 찍어 주세요.'
        : '화면 수평선 기준이에요. 체중 분배는 알 수 없어요.';
    return [
      ['어깨 높이 차이', degrees(shoulders), highSide(shoulders)],
      ['골반 높이 차이', degrees(pelvis), highSide(pelvis)],
      message,
    ];
  }
  if (left.knee == null || right.knee == null)
    message = '무릎과 발목이 보이는 구간을 확인해 주세요.';
  else message = '좌우는 사람 기준이에요. 다리를 펴면 180°에 가까워요.';
  return [
    ['왼쪽 무릎', degrees(left.knee), '고관절 ' + degrees(left.hip)],
    ['오른쪽 무릎', degrees(right.knee), '고관절 ' + degrees(right.hip)],
    message,
  ];
}

function text(id, value) {
  const node = el(id);
  if (node.textContent !== value) node.textContent = value;
}
function pressed(button, active) {
  const value = String(active);
  if (button.getAttribute('aria-pressed') !== value) button.setAttribute('aria-pressed', value);
}

export function createReview(jump, repaint) {
  let mode = 'angles',
    samples = [],
    references = [],
    scenes = [],
    aspect,
    selected = 0;
  const plot = (showHeight = false) =>
    setTrend(mode, samples, references, aspect, showHeight || el('inspector').hidden);
  const referenceAt = (t) => standingAt(samples, references, t);
  const flags = createFlags((mode, time) => {
    selectMode(mode);
    jump(time);
    if (window.matchMedia('(max-width: 860px)').matches) {
      el('player').scrollIntoView({ block: 'start' });
    }
  });
  // 하나의 동작에서 서기와 최저점을 오갈 때 다음 동작의 기준이 섞이지 않도록 시각을 짝짓는다.
  function setData(frames, bottoms, ratio) {
    samples = frames;
    aspect = ratio;
    selected = 0;
    references = standingSeries(samples, aspect);
    const result = flags.setData(samples, references, bottoms, aspect);
    scenes = bottoms.map(({ t }) => ({ t, start: referenceAt(t)?.t }));
    el('inspector').hidden = !frames.some((f) => f.points);
    plot();
    el('compare').hidden = !scenes.length;
    el('inspector')
      .querySelectorAll('details')
      .forEach((node) => (node.open = false));
    if (el('inspector').hidden) {
      for (const id of ['valueA', 'valueB', 'subA', 'subB', 'reading', 'bottom']) text(id, '');
    }
    return result;
  }

  function syncScene(t) {
    if (!scenes.length) return;
    const next = sampleIndex(scenes, t);
    // 최저점 사이에서는 다음 동작의 서기가 관측되면 그 동작으로 전환한다.
    if (next === scenes.length) selected = next - 1;
    else if (!next || t >= (scenes[next].start ?? scenes[next].t) - 0.001) selected = next;
    else selected = next - 1;
    const scene = scenes[selected];
    el('earlier').disabled = selected === 0;
    el('later').disabled = selected === scenes.length - 1;
    el('standing').disabled = scene.start == null;
    pressed(el('standing'), Math.abs(t - scene.start) < 0.001);
    pressed(el('bottom'), Math.abs(t - scene.t) < 0.001);
    text('bottom', '최저점 ' + (selected + 1) + ' / ' + scenes.length);
  }

  function guide(points, t) {
    return { mode, form: measureForm(points, aspect, referenceAt(t)) };
  }
  function update(points, t) {
    const info = guide(points, t);
    const base = info.form?.reference;
    const [a, b, hint] = describe(mode, info.form, base);
    for (const [id, values] of [
      ['A', a],
      ['B', b],
    ]) {
      text('label' + id, values[0]);
      text('value' + id, values[1]);
      text('sub' + id, values[2]);
    }
    text('reading', info.form ? hint : '이 구간에서는 전신을 확인하기 어려워요.');
    syncScene(t);
    flags.update(t);
    return info;
  }

  text('method', methods[mode]);
  const buttons = document.querySelectorAll('[data-mode]');
  function selectMode(next) {
    mode = next;
    buttons.forEach((item) => pressed(item, item.dataset.mode === mode));
    text('method', methods[mode]);
    plot();
  }
  for (const button of buttons)
    button.onclick = () => {
      selectMode(button.dataset.mode);
      repaint();
    };
  el('switchChart').onclick = () => {
    plot(!el('chartKey').hidden);
    repaint();
  };
  el('standing').onclick = () => jump(scenes[selected].start);
  el('bottom').onclick = () => jump(scenes[selected].t);
  el('earlier').onclick = () => jump(scenes[selected - 1].t);
  el('later').onclick = () => jump(scenes[selected + 1].t);
  return { setData, update, guide };
}
