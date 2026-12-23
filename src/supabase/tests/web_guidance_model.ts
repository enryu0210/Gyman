// 격리 서버에서 모델 요청 직전의 실제 입력을 검사한다. 예상하지 않은 외부 요청은 보내지 않는다.
const localFetch = globalThis.fetch;
const localOrigin = new URL(Deno.env.get("SUPABASE_URL")!).origin;

globalThis.fetch = async (input, init) => {
  const url = new URL(input instanceof Request ? input.url : String(input));
  if (url.origin === localOrigin) return localFetch(input, init);
  if (url.hostname !== "generativelanguage.googleapis.com") {
    throw new Error("허용되지 않은 외부 요청");
  }
  const request = JSON.parse(String(init?.body));
  const prompt: string = request.contents[0].parts[0].text;
  const renewal = prompt.includes("재등록 유도 메시지");
  const sensitive = prompt.includes("기초 연습");
  const required = [
    sensitive ? "{{NAME}} 기초 연습" : "{{NAME}} 균형 연습",
    ...(renewal
      ? ["실제 참여 2회", "잔여 3회", "{{NAME}} 스쿼트: 20kg → 30kg (+10kg)"]
      : ["최근 운동 종목: {{NAME}} 스쿼트"]),
  ];
  const forbidden = ["한별검증", "하늘검증", "비공개", "미완료", "private-file.mp4"];
  if (renewal) {
    forbidden.push("체형 제약", "공개 관찰", "중심 이동");
    if (sensitive) required.push("체중: 71.0kg → 70.0kg (-1.0kg)");
  } else {
    required.push("영상 지적: knee / {{NAME}} 중심 이동 / {{NAME}} 동작 연습");
    forbidden.push("20kg", "30kg", "인바디", "71.0kg");
    if (sensitive) required.push("체형 제약", "공개 관찰", "진단 아님");
  }
  if (!sensitive) forbidden.push("체형 제약", "공개 관찰", "동작 큐", "인바디", "71.0kg");
  // 실제 회원 정보나 요청 본문은 실패 로그에도 남기지 않는다.
  if (required.some((s) => !prompt.includes(s)) || forbidden.some((s) => prompt.includes(s))) {
    return new Response("검증용 근거 또는 마스킹 불일치", { status: 422 });
  }
  const text = renewal
    ? "{{NAME}}님, 스쿼트가 20kg에서 30kg으로 늘었어요. 다음 단계도 함께해요."
    : "{{NAME}}님, 지난 수업의 스쿼트 자세를 함께 확인해요.";
  return Response.json({ candidates: [{ content: { parts: [{ text }] } }] });
};
