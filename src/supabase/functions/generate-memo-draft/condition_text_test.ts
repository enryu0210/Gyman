import assert from "node:assert/strict";
import { test } from "node:test";
import { conditionInKorean, localizeMemoConditions } from "./condition_text.ts";

test("수업 입력의 세 코드와 한글 라벨이 일치한다", () => {
  assert.equal(conditionInKorean(" Good "), "좋음");
  assert.equal(conditionInKorean("normal"), "보통");
  assert.equal(conditionInKorean("BAD"), "나쁨");
});

test("미입력과 기존 자유 입력의 의미를 바꾸지 않는다", () => {
  assert.equal(conditionInKorean(null), "");
  assert.equal(conditionInKorean("   "), "");
  assert.equal(conditionInKorean("  평소보다 피곤함  "), "평소보다 피곤함");
  assert.equal(conditionInKorean("normal recovery"), "normal recovery");
});

test("모델이 컨디션 코드나 마크다운을 남겨도 저장 전 보정한다", () => {
  const result = localizeMemoConditions("컨디션은 `normal` 상태로 확인됨. 컨디션: GOOD, 컨디션(bad)");
  assert.equal(result, "컨디션은 보통 상태로 확인됨. 컨디션: 좋음, 컨디션(나쁨)");
});

test("운동 종목과 자유 문장, 마스킹 토큰은 보존한다", () => {
  const text = "{{NAME}} 회원 Good Morning, 컨디션: Good morning, 컨디션은 normality, 컨디션 피곤함";
  assert.equal(localizeMemoConditions(text), text);
});
