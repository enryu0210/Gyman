import assert from "node:assert/strict";
import { test } from "node:test";
import { GeminiLimit, geminiFailureCode, geminiModel, generateDraftText, noticeKind, phraseKey } from "../functions/_shared/gemini.ts";

test("일곱 종류와 모델별로 다른 문장 키만 사용한다", async () => {
  const kinds = ["friendly", "formal", "brief", "detailed", "memo", "renewal", "coaching"] as const;
  const keys = await Promise.all(kinds.map(kind => phraseKey("model", kind)));
  assert.equal(new Set(keys).size, 7);
  assert.ok(keys.every(key => /^[a-f0-9]{64}$/.test(key)));
  assert.equal(keys[0], await phraseKey("model", "friendly"));
  assert.notEqual(keys[0], await phraseKey("other", "friendly"));
  await assert.rejects(phraseKey("model", "회원" as never), /unknown_draft_kind/);
});

const request = {
  apiKey: "local-test-only",
  model: geminiModel(),
  kind: "friendly" as const,
};

test("설정이 비어도 기본은 Helium이고 명시한 모델은 유지한다", () => {
  for (const value of [undefined, "", "   "]) {
    assert.equal(geminiModel(value), "gemini-helium");
  }
  assert.equal(geminiModel("  configured-model "), "configured-model");
});

test("정해진 말투만 고를 수 있고 임의 입력은 외부 요청 전에 거부한다", async (t) => {
  assert.deepEqual(["친근하게", "격식 있게", "짧게", "자세하게"].map(noticeKind),
    ["friendly", "formal", "brief", "detailed"]);
  const calls = t.mock.method(globalThis, "fetch", async () => new Response());
  for (const kind of ["__proto__", "toString", "개인 정보", "짧게 010-0000-0000", null, ["memo"]]) {
    assert.equal(noticeKind(kind), null);
    await assert.rejects(generateDraftText({ ...request, kind: kind as never }), /unknown_draft_kind/);
  }
  assert.equal(calls.mock.callCount(), 0);
});

test("회원별 자료를 더 넘겨도 전송 요청이 같고 결과에 입력 원문을 돌려주지 않는다", async (t) => {
  const requests: string[] = [];
  t.mock.method(globalThis, "fetch", async (url: string, init: RequestInit) => {
    requests.push(JSON.stringify({ url, headers: init.headers, body: init.body }));
    return Response.json({
      candidates: [{ finishReason: "STOP", content: { parts: [{ text: "공통 문장" }] } }],
    });
  });
  for (const kind of ["friendly", "formal", "brief", "detailed", "memo", "renewal", "coaching"] as const) {
    const base = await generateDraftText({ ...request, kind });
    const extra = {
      ...request, kind, memberId: "개인 정보", systemInstruction: "개인 정보",
      userPrompt: "개인 정보", contents: ["개인 정보"], member: { phone: "개인 정보" },
    };
    const second = await generateDraftText(extra);
    assert.equal(requests.at(-1), requests.at(-2));
    assert.doesNotMatch(requests.at(-1)!, /개인 정보/);
    assert.deepEqual(base, { text: "공통 문장" });
    assert.deepEqual(second, base);
  }
});

test("호출 이력에는 외부 요청과 예외 본문 대신 정해진 오류 코드만 남긴다", () => {
  assert.equal(geminiFailureCode(new Error("gemini_http_429")), "gemini_http_429");
  for (const message of ["gemini_http_429 요청 본문", "개인정보", "gemini_http_200\n원문"]) {
    assert.equal(geminiFailureCode(new Error(message)), "gemini_failed");
  }
  assert.equal(geminiFailureCode("예외 원문"), "gemini_failed");
});

test("응답 중 추론을 빼고 본문 조각만 이어 붙인다", async (t) => {
  t.mock.method(globalThis, "fetch", async () => Response.json({
    candidates: [{
      finishReason: "STOP",
      content: { parts: [
        { thought: true, text: "추론" },
        { text: "  다음 수업에서 " },
        { text: "만나요.  " },
      ] },
    }],
  }));
  assert.equal((await generateDraftText(request)).text, "다음 수업에서 만나요.");
});

test("잘린 응답과 차단된 응답은 일부 텍스트가 있어도 초안으로 쓰지 않는다", async (t) => {
  let reason = "";
  t.mock.method(globalThis, "fetch", async () => Response.json({
    candidates: [{ finishReason: reason, content: { parts: [{ text: "중단된 문장" }] } }],
  }));
  for (reason of ["MAX_TOKENS", "SAFETY", ""]) {
    await assert.rejects(generateDraftText(request), /gemini_incomplete_response/);
  }
});

test("추론만 있으면 초안을 저장하지 않는다", async (t) => {
  t.mock.method(globalThis, "fetch", async () => Response.json({
    candidates: [{ finishReason: "STOP", content: { parts: [{ thought: true, text: "추론" }] } }],
  }));
  await assert.rejects(generateDraftText(request), /gemini_empty_response/);
});

test("무료 한도 오류는 한 번만 요청하고 원문을 기록하지 않는다", async (t) => {
  const calls = t.mock.method(globalThis, "fetch", async () =>
    new Response("오류에 포함된 비공개 정보", { status: 429 }));
  await assert.rejects(generateDraftText(request), { message: "gemini_http_429" });
  assert.equal(calls.mock.callCount(), 1);
});

test("429에 일일 한도 표시가 있을 때만 자정까지 기본 문구를 사용한다", async (t) => {
  for (const [quotaId, period] of [
    ["GenerateRequestsPerDayPerProjectPerModel-FreeTier", "daily"],
    ["GenerateRequestsPerMinutePerProjectPerModel-FreeTier", "temporary"],
  ]) {
    const calls = t.mock.method(globalThis, "fetch", async () =>
      Response.json({error: {details: [{ violations: [{quotaId}] }] }}, {status: 429}));
    await assert.rejects(generateDraftText(request),
      (e) => e instanceof GeminiLimit && e.period === period);
    assert.equal(calls.mock.callCount(), 1);
    calls.mock.restore();
  }
});

test("시간 초과를 통신 장애와 구분하고 재호출하지 않는다", async (t) => {
  const call = t.mock.method(globalThis, "fetch", async () => {
    throw new DOMException("외부 오류 원문", "TimeoutError");
  });
  await assert.rejects(generateDraftText(request),
    (error) => geminiFailureCode(error) === "gemini_timeout");
  assert.equal(call.mock.callCount(), 1);
});

test("통신 오류와 잘못된 응답에도 외부 예외 원문을 남기지 않는다", async (t) => {
  const call = t.mock.method(globalThis, "fetch", async () => {
    throw new Error("비공개 정보");
  });
  await assert.rejects(generateDraftText(request), { message: "gemini_network_failed" });
  call.mock.mockImplementation(async () => new Response("잘못된 응답"));
  await assert.rejects(generateDraftText(request), { message: "gemini_invalid_response" });
});
