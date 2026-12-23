// 서비스별로 다른 기본 모델이나 요청 형식을 써서 일부 초안만 실패하는 일을 막는다.
const DEFAULT_MODEL = "gemini-helium";

export function geminiModel(configured?: string): string {
  return configured?.trim() || DEFAULT_MODEL;
}

interface DraftRequest {
  apiKey: string;
  model: string;
  systemInstruction: string;
  userPrompt: string;
}

interface TextPart {
  text?: string;
  thought?: boolean;
}

export async function generateDraftText(
  { apiKey, model, systemInstruction, userPrompt }: DraftRequest,
): Promise<string> {
  const endpoint = "https://generativelanguage.googleapis.com/v1beta/models/" +
    encodeURIComponent(model) + ":generateContent";
  // Helium의 기본 추론량은 높다. 짧은 한국어 초안에서는 최소 단계로 지연을 줄인다.
  // 다른 모델로 명시적으로 바꾼 경우에는 해당 모델의 기본 추론 설정을 따른다.
  const thinkingConfig = model === DEFAULT_MODEL
    ? { thinkingLevel: "MINIMAL", includeThoughts: false }
    : undefined;
  const response = await fetch(endpoint, {
    method: "POST",
    headers: { "Content-Type": "application/json", "x-goog-api-key": apiKey },
    body: JSON.stringify({
      systemInstruction: { parts: [{ text: systemInstruction }] },
      contents: [{ role: "user", parts: [{ text: userPrompt }] }],
      generationConfig: { maxOutputTokens: 1024, thinkingConfig },
    }),
    signal: AbortSignal.timeout(30000),
  }).catch(() => {
    // 호출 로그에 인증 정보나 입력 문구가 남지 않도록 외부 예외를 그대로 전달하지 않는다.
    throw new Error("gemini_network_failed");
  });
  if (!response.ok) {
    // 한도를 다 써도 다른 모델로 자동 전환하거나 반복 요청하지 않는다.
    throw new Error(`gemini_http_${response.status}`);
  }

  const data = await response.json().catch(() => {
    throw new Error("gemini_invalid_response");
  });
  const candidate = data?.candidates?.[0];
  // 토큰 한도나 안전 필터로 중단된 안내는 문장 일부가 있어도 검수함에 넣지 않는다.
  if (candidate?.finishReason !== "STOP") {
    throw new Error("gemini_incomplete_response");
  }
  const parts = candidate.content?.parts;
  const text = Array.isArray(parts)
    ? parts.filter((part: TextPart) =>
      part && part.thought !== true && typeof part.text === "string"
    ).map((part: TextPart) => part.text).join("").trim()
    : "";
  if (!text) throw new Error("gemini_empty_response");
  return text;
}
