import assert from "node:assert/strict";
import { test } from "node:test";
import {
  buildCoachingGuide,
  type CoachingInput,
  hasCoachingEvidence,
} from "./coaching_guide.ts";

const empty = (): CoachingInput => ({
  realName: "한회원",
  constraints: [],
  rules: [],
  marks: [],
  exercises: [],
});

test("공통 규칙만으로는 회원의 근거가 되지 않는다", () => {
  const input = empty();
  input.rules.push({ condition_code: "custom", cue: "숨김" });
  assert.equal(hasCoachingEvidence(input), false);
  assert.ok(!buildCoachingGuide(input, "격려").includes("숨김"));
});

test("공개 설명과 관련 규칙이 없는 특이사항은 초안에 쓰지 않는다", () => {
  const input = empty();
  input.constraints.push({ code: "a", source: "medical", member_note: " " });
  assert.equal(hasCoachingEvidence(input), false);
  input.rules.push({ condition_code: "a", cue: "공개 동작" });
  assert.equal(hasCoachingEvidence(input), true);
});

test("공개 코멘트와 최근 종목은 각각 근거가 된다", () => {
  assert.ok(hasCoachingEvidence({ ...empty(), marks: ["영상 코멘트"] }));
  assert.ok(hasCoachingEvidence({ ...empty(), exercises: ["스쿼트"] }));
});

test("회원이 제공한 이력과 트레이너의 관찰을 구분하고 관련 규칙만 표시한다", () => {
  const input = empty();
  input.constraints.push(
    { code: "a", source: "medical", member_note: "공개 이력" },
    { code: "b", source: "trainer_observation", member_note: "자세 관찰" },
  );
  input.rules.push(
    { condition_code: "b", cue: "관련 규칙" },
    { condition_code: "c", cue: "무관한 규칙" },
  );
  assert.ok(hasCoachingEvidence(input));
  const guide = buildCoachingGuide(input, "격려");
  assert.match(guide, /회원이 알려 준 진단 이력 · 공개 이력/);
  assert.match(guide, /트레이너 관찰 · 자세 관찰/);
  assert.match(guide, /관련 규칙/);
  assert.doesNotMatch(guide, /무관한 규칙/);
});

test("개인별 내용은 서버가 조립하고 모델 응답과 무관하게 안전 안내로 마친다", () => {
  const guide = buildCoachingGuide({
    ...empty(), exercises: ["스쿼트"], marks: ["영상 코멘트"],
  }, "함께 연습해요.");
  assert.match(guide, /^한회원님, 함께 연습해요\./);
  assert.match(guide, /스쿼트/);
  assert.match(guide, /영상 코멘트/);
  assert.ok(guide.endsWith("통증이 있으면 운동을 멈추고 트레이너나 의료기관과 상의하세요."));
});
