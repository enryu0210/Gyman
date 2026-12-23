// 서버에서만 조립한다. 트레이너 전용 메모와 영상 파일 경로는 입력으로 받지 않는다.
export interface CoachingInput {
  realName: string;
  constraints: { code: string; source: string; member_note: string | null }[];
  rules: { condition_code: string; cue: string }[];
  marks: string[];
  exercises: string[];
}

export function hasCoachingEvidence(input: CoachingInput): boolean {
  // 비공개 기록만 있는 경우에는 공개할 근거가 없으므로 생성을 중단한다.
  return input.marks.length > 0 || input.exercises.length > 0 ||
    input.constraints.some((row) => row.member_note?.trim() ||
      input.rules.some((rule) => rule.condition_code === row.code && rule.cue.trim()));
}

export function buildCoachingGuide(input: CoachingInput, encouragement: string): string {
  const lines = [`${input.realName}님, ${encouragement}`];
  if (input.exercises.length) {
    lines.push(`최근 수업에서 연습한 동작을 함께 복습해요. (${input.exercises.slice(0, 3).join(", ")})`);
  }
  for (const comment of input.marks.slice(0, 2)) {
    lines.push(`• 영상에서 확인한 점 · ${comment}`);
  }
  const activeCodes = new Set(input.constraints.map((item) => item.code));
  for (const item of input.constraints.filter((row) => row.member_note?.trim()).slice(0, 2)) {
    // 임의로 진단명이나 내부 분류명을 붙이지 않고 공개 설명의 출처만 표시한다.
    const source = item.source === "medical" ? "회원이 알려 준 진단 이력" : "트레이너 관찰";
    lines.push(`• ${source} · ${item.member_note!.trim()}`);
  }
  for (const rule of input.rules.filter((item) => activeCodes.has(item.condition_code)).slice(0, 2)) {
    lines.push(`• 연습할 때 참고할 점 · ${rule.cue}`);
  }
  // 안전 문구는 모델 응답에 맡기지 않아 항상 마지막에 표시한다.
  lines.push("통증이 있으면 운동을 멈추고 트레이너나 의료기관과 상의하세요.");
  return lines.join("\n");
}
