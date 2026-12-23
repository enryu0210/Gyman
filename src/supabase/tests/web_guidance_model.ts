import { installGeminiMock } from "./web_gemini_model.ts";

installGeminiMock((prompt) => {
  if (prompt.includes("회원에게 보내는 일반적인 안내")) {
    if (!prompt.includes("{{NAME}}") || /한별검증|하늘검증/.test(prompt)) {
      return new Response("안내 마스킹 불일치", { status: 422 });
    }
    return "{{NAME}}님, 다음 수업에서 만나요.";
  }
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
  return renewal
    ? "{{NAME}}님, 스쿼트가 20kg에서 30kg으로 늘었어요. 다음 단계도 함께해요."
    : "{{NAME}}님, 지난 수업의 스쿼트 자세를 함께 확인해요.";
});
