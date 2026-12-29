// 정면 스쿼트에만 적용한다. 다른 운동의 관절 이동을 같은 기준으로 해석하지 않는다.
export const minSeconds = 0.3;

export function squatRules(base, initial, prior) {
  const direction = Math.sign(base.ankleSpan);
  const knees = (form) => {
    // 발목에 비해 실제로 안쪽으로 움직인 무릎이 있어야 단순한 화면 축소와 구별된다.
    const inward = Math.max(-direction * form.left.travel, direction * form.right.travel);
    return form.narrowing >= 20 - 1e-6 && form.spacing <= -12 && inward >= 4 ? form.narrowing : 0;
  };
  const balance = (form) => {
    // 발목선까지 함께 돌아간 경우 카메라 기울기를 골반 변화로 세지 않는다.
    const roll = form.footTilt - (initial.footTilt + prior.footTilt) / 2;
    const raw = form.pelvis - (initial.pelvis + prior.pelvis) / 2;
    const change = raw - roll;
    // 발목선만 변한 경우에는 골반 이상 신호를 새로 만들지 않는다.
    if (Math.abs(raw) < 5 || raw * change <= 0) return 0;
    // 항상 기울어진 카메라나 원래 기울어져 있던 골반이 수평으로 돌아오는 경우를 거른다.
    return Math.abs(change) >= 7 && Math.abs(form.pelvis - roll) >= 6 && change * (form.pelvis - roll) > 0
      ? change
      : 0;
  };
  return { knees, balance };
}
