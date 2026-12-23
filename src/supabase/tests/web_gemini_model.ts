// 실제 호출 직전의 URL, 헤더, 요청 본문 전체를 독립된 허용 목록과 대조한다.
// 회원마다 새로운 수치나 자유 문장이 조금이라도 붙으면 가상 모델도 요청을 거부한다.
const templates = new Map([
  ["궁금한 점을 편하게 물어보도록 권하는 따뜻한 안내 문장을 작성하세요.", "다음 수업에서 만나요."],
  ["문의가 있으면 알려 달라는 정중한 안내 문장을 작성하세요.", "궁금한 사항은 언제든 문의해 주세요."],
  ["질문을 환영하는 짧은 한 문장을 작성하세요.", "편하게 물어보세요."],
  ["궁금한 점이나 요청 사항을 편하게 나눌 수 있도록 두 문장으로 안내하세요.", "질문을 환영합니다. 편하게 알려 주세요."],
  ["트레이너가 지난 수업에서 기억에 남는 점을 물을 수 있는 짧은 질문 하나를 작성하세요.", "지난 수업에서 기억에 남는 점은 무엇인가요?"],
  ["다음 운동 계획과 수업 연장을 부담 없이 상의하도록 제안하는 두 문장을 작성하세요. 결제를 재촉하지 마세요.", "다음 운동 계획을 함께 정해요. 수업 연장도 편하게 상의해요."],
  ["동작을 연습할 때 트레이너와 함께 자세를 확인하자는 격려 문장을 작성하세요. 진단이나 교정 효과를 단정하지 마세요.", "함께 자세를 확인해요."],
]);

const localFetch = globalThis.fetch;
const localOrigin = new URL(Deno.env.get("SUPABASE_URL")!).origin;
globalThis.fetch = async (input, init) => {
  const url = new URL(input instanceof Request ? input.url : String(input));
  if (url.origin === localOrigin) return localFetch(input, init);
  const headers = new Headers(init?.headers);
  if (url.href !== "https://generativelanguage.googleapis.com/v1beta/models/gemini-helium:generateContent" ||
    init?.method !== "POST" || headers.get("x-goog-api-key") !== "local-test-only" ||
    headers.get("content-type") !== "application/json" || [...headers].length !== 2) {
    throw new Error("외부 요청 경로 또는 헤더 불일치");
  }
  const prompt = JSON.parse(String(init.body)).contents[0].parts[0].text;
  const expected = {
    systemInstruction: { parts: [{
      text: "PT 트레이너가 사용할 한국어 문장만 작성하세요. 인사말, 이름, 숫자, 일정, 성과, 건강 상태, 운동 처방을 넣지 마세요. 사실을 추측하지 마세요.",
    }] },
    contents: [{ role: "user", parts: [{ text: prompt }] }],
    generationConfig: {
      maxOutputTokens: 1024,
      thinkingConfig: { thinkingLevel: "MINIMAL", includeThoughts: false },
    },
  };
  const text = templates.get(prompt);
  if (!text || JSON.stringify(expected) !== init.body) {
    // 거절한 원문이나 회원 자료는 오류 로그에도 기록하지 않는다.
    return new Response("승인되지 않은 AI 입력", { status: 422 });
  }
  // 격식체 요청으로 실제 한도를 소모하지 않고 제공자의 일일 제한을 재현한다.
  if (prompt === "문의가 있으면 알려 달라는 정중한 안내 문장을 작성하세요.") {
    return Response.json({ error: { details: [{ violations: [{ quotaId: "GenerateRequestsPerDayPerProjectPerModel-FreeTier" }] }] } }, { status: 429 });
  }
  const parts = [{ thought: true, text: "검수용 추론 조각" }, { text }];
  return Response.json({ candidates: [{ finishReason: "STOP", content: { parts } }] });
};
