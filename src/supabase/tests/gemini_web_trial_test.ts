import assert from "node:assert/strict";
import { test } from "node:test";
import { checkFixedDrafts } from "./gemini_web_trial.ts";

test("무료 사용 확인 전이거나 시험 키가 없으면 전송하지 않는다", async (t) => {
  const request = t.mock.method(
    globalThis,
    "fetch",
    async () => new Response(null, { status: 429 }),
  );
  assert.equal(await checkFixedDrafts(false, "local-only", () => {}), false);
  assert.equal(await checkFixedDrafts(true, undefined, () => {}), false);
  assert.equal(request.mock.calls.length, 0);
  assert.equal(await checkFixedDrafts(true, "local-only", () => {}), false);
  assert.equal(request.mock.calls.length, 1);
});

test("네 종류의 고정 문장만 호출하며 응답 시간과 본문을 분리한다", async (t) => {
  const prompts = new Set();
  t.mock.method(
    globalThis,
    "fetch",
    async (_url: string, init: RequestInit) => {
      prompts.add(JSON.parse(String(init.body)).contents[0].parts[0].text);
      return Response.json({
        candidates: [{
          finishReason: "STOP",
          content: { parts: [{ text: "가상 문장" }] },
        }],
      });
    },
  );
  const output: string[] = [];
  assert.equal(
    await checkFixedDrafts(true, "local-only", (line) => output.push(line)),
    true,
  );
  assert.equal(prompts.size, 4);
  assert.equal(output.filter((line) => line.includes("ms")).length, 4);
  assert.equal(output.filter((line) => line === "가상 문장").length, 4);
});
