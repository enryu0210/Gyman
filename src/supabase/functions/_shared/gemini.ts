// 서비스별로 다른 기본 모델이나 요청 형식을 써서 일부 초안만 실패하는 일을 막는다.
const DEFAULT_MODEL = "gemini-helium";

export function geminiModel(configured?: string): string {
  return configured?.trim() || DEFAULT_MODEL;
}

// 요금제 변경이나 동의 상태와 무관하게 동일한 경계를 둔다. 호출자는 문장이나 회원 자료를
// 전달할 수 없고, 아래에 미리 작성된 요청 가운데 하나만 선택할 수 있다.
const instructions =
  "PT 트레이너가 사용할 한국어 문장만 작성하세요. 인사말, 이름, 숫자, 일정, 성과, 건강 상태, 운동 처방을 넣지 마세요. 사실을 추측하지 마세요.";

const prompts = Object.freeze({
  friendly: "궁금한 점을 편하게 물어보도록 권하는 따뜻한 안내 문장을 작성하세요.",
  formal: "문의가 있으면 알려 달라는 정중한 안내 문장을 작성하세요.",
  brief: "질문을 환영하는 짧은 한 문장을 작성하세요.",
  detailed: "궁금한 점이나 요청 사항을 편하게 나눌 수 있도록 두 문장으로 안내하세요.",
  memo: "트레이너가 지난 수업에서 기억에 남는 점을 물을 수 있는 짧은 질문 하나를 작성하세요.",
  renewal: "다음 운동 계획과 수업 연장을 부담 없이 상의하도록 제안하는 두 문장을 작성하세요. 결제를 재촉하지 마세요.",
  coaching: "동작을 연습할 때 트레이너와 함께 자세를 확인하자는 격려 문장을 작성하세요. 진단이나 교정 효과를 단정하지 마세요.",
});

export type DraftKind = keyof typeof prompts;

// 외부에 보낸 고정 지시가 바뀌면 이전 문장이 섞이지 않게 한다.
// 회원, 센터, 검수 내용은 키에도 재사용할 원문에도 포함하지 않는다.
export async function phraseKey(model: string, kind: DraftKind): Promise<string> {
  if (typeof kind !== "string" || !Object.hasOwn(prompts, kind)) throw new Error("unknown_draft_kind");
  const source = JSON.stringify([model, kind, instructions, prompts[kind]]);
  const digest = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(source));
  return Array.from(new Uint8Array(digest), (n) => n.toString(16).padStart(2, "0")).join("");
}

interface DraftRequest {
  apiKey: string;
  model: string;
  kind: DraftKind;
}

// 화면의 선택지와 일치하는 경우에만 고정 문장을 고른다. 자유 입력은 전달하지 않는다.
export function noticeKind(tone: unknown): DraftKind | null {
  switch (tone) {
    case "친근하게": return "friendly";
    case "격식 있게": return "formal";
    case "짧게": return "brief";
    case "자세하게": return "detailed";
    default: return null;
  }
}

interface TextPart {
  text?: string;
  thought?: boolean;
}

// 오류 본문은 보관하지 않고 제공자가 일일 한도를 명시했는지만 확인한다.
export class GeminiLimit extends Error {
  readonly period: "daily" | "temporary";
  constructor(period: "daily" | "temporary") {
    super("gemini_http_429");
    this.period = period;
  }
}

export async function generateDraftText(
  { apiKey, model, kind }: DraftRequest,
): Promise<{ text: string }> {
  // 외부 호출 직전에 런타임에서도 검사해 잘못된 선택은 네트워크 요청 전에 중단한다.
  if (typeof kind !== "string" || !Object.hasOwn(prompts, kind)) {
    throw new Error("unknown_draft_kind");
  }
  const userPrompt = prompts[kind];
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
      systemInstruction: { parts: [{ text: instructions }] },
      contents: [{ role: "user", parts: [{ text: userPrompt }] }],
      generationConfig: { maxOutputTokens: 1024, thinkingConfig },
    }),
    // 실제 호출이 30초를 넘기도 한다. 중복 요청 잠금 90초 안에 저장할 여유를 둔다.
    signal: AbortSignal.timeout(70000),
  }).catch((error: unknown) => {
    // 호출 로그에 인증 정보나 입력 문구가 남지 않도록 외부 예외를 그대로 전달하지 않는다.
    if (error instanceof DOMException && error.name === "TimeoutError") {
      throw new Error("gemini_timeout");
    }
    throw new Error("gemini_network_failed");
  });
  if (response.status === 429) {
    const details = (await response.json().catch(() => null))?.error?.details;
    const daily = Array.isArray(details) && details.some((detail) =>
      Array.isArray(detail?.violations) && detail.violations.some(
        (v: { quotaId?: string }) => typeof v?.quotaId === "string" && /perDay/i.test(v.quotaId)
      )
    );
    throw new GeminiLimit(daily ? "daily" : "temporary");
  }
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
  // 호출자가 DB에 요청 원문을 복제할 수 없게 생성 결과만 돌려준다.
  return { text };
}

// 외부 오류와 예외 메시지에는 요청 본문이 섞일 수 있어 사전에 정의한 코드만 남긴다.
export function geminiFailureCode(error: unknown): string {
  if (error instanceof Error &&
    /^gemini_(http_[1-5][0-9]{2}|timeout|network_failed|invalid_response|incomplete_response|empty_response)$/.test(error.message)
  ) return error.message;
  return "gemini_failed";
}
