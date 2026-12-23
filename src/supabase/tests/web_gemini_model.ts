// 응답 대역은 격리 서버에서만 설치한다. 인증과 DB 이외의 네트워크 요청은 밖으로 보내지 않는다.
export function installGeminiMock(reply: (prompt: string) => string | Response) {
  const localFetch = globalThis.fetch;
  const localOrigin = new URL(Deno.env.get("SUPABASE_URL")!).origin;
  globalThis.fetch = async (input, init) => {
    const url = new URL(input instanceof Request ? input.url : String(input));
    if (url.origin === localOrigin) return localFetch(input, init);
    const endpoint = "https://generativelanguage.googleapis.com/v1beta/models/gemini-helium:generateContent";
    const headers = new Headers(init?.headers);
    if (url.href !== endpoint || init?.method !== "POST" ||
      headers.get("x-goog-api-key") !== "local-test-only") {
      throw new Error("모델 경로나 테스트용 인증 설정 불일치");
    }
    const request = JSON.parse(String(init.body));
    const config = request.generationConfig;
    if (!request.systemInstruction?.parts?.[0]?.text ||
      config?.thinkingConfig?.thinkingLevel !== "MINIMAL" ||
      config.thinkingConfig.includeThoughts !== false ||
      "thinkingBudget" in config.thinkingConfig || "temperature" in config) {
      return new Response("Helium 요청 형식 불일치", { status: 400 });
    }
    const result = reply(request.contents[0].parts[0].text);
    if (result instanceof Response) return result;
    // 모델이 추론을 별도 조각으로 반환해도 본문만 저장되는지 검사한다.
    const parts = [{ thought: true, text: "검수용 추론 조각" }, { text: result }];
    return Response.json({ candidates: [{ finishReason: "STOP", content: { parts } }] });
  };
}
