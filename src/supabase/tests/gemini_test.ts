import assert from "node:assert/strict";
import { test } from "node:test";
import { geminiModel, generateDraftText } from "../functions/_shared/gemini.ts";

const request = {
  apiKey: "local-test-only",
  model: geminiModel(),
  systemInstruction: "안내 본문만 작성한다.",
  userPrompt: "가상 수업 안내",
};

test("설정이 비어도 기본은 Helium이고 명시한 모델은 유지한다", () => {
  for (const value of [undefined, "", "   "]) {
    assert.equal(geminiModel(value), "gemini-helium");
  }
  assert.equal(geminiModel("  configured-model "), "configured-model");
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
  assert.equal(await generateDraftText(request), "다음 수업에서 만나요.");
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

test("통신 오류와 잘못된 응답에도 외부 예외 원문을 남기지 않는다", async (t) => {
  const call = t.mock.method(globalThis, "fetch", async () => {
    throw new Error("비공개 정보");
  });
  await assert.rejects(generateDraftText(request), { message: "gemini_network_failed" });
  call.mock.mockImplementation(async () => new Response("잘못된 응답"));
  await assert.rejects(generateDraftText(request), { message: "gemini_invalid_response" });
});
