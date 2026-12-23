import {
  geminiFailureCode,
  geminiModel,
  generateDraftText,
} from "../functions/_shared/gemini.ts";

// 모델의 무료 지원 여부와 실제 키가 속한 프로젝트의 과금 상태는 다르다.
// 결제 등급과 네 건의 잔여 무료 한도를 별도로 확인한 뒤에만 실행한다.
export async function checkFixedDrafts(
  verifiedFree: boolean,
  apiKey: string | undefined,
  report: (line: string) => void,
) {
  if (!verifiedFree || !apiKey?.trim()) {
    report(
      "무료 등급과 사용 가능 한도 확인 전입니다. 외부 요청을 보내지 않았습니다.",
    );
    return false;
  }
  for (
    const [kind, label] of [
      ["friendly", "회원 안내"],
      ["memo", "트레이너 메모"],
      ["renewal", "재등록 안내"],
      ["coaching", "코칭 가이드"],
    ] as const
  ) {
    const start = performance.now();
    try {
      // 회원 자료, 자유 입력, 특정 센터와 연결된 주소는 받지 않는다.
      const { text } = await generateDraftText({
        model: geminiModel(),
        kind,
        apiKey,
      });
      const ms = Math.round(performance.now() - start);
      const korean = /[가-힣]/.test(text);
      report(
        `${label} · ${ms}ms · ${korean ? "한국어 포함" : "한국어 확인 필요"}`,
      );
      // 자연스러움과 과장 표현은 사람이 확인한다. 운영 DB에는 저장하지 않는다.
      report(text.replace(/[\u0000-\u001f\u007f-\u009f]/g, " "));
    } catch (failure) {
      report(`${label} · ${geminiFailureCode(failure)} · 남은 요청 중단`);
      return false;
    }
  }
  return true;
}

// 자동 검사에서 별도 인수가 없으면 키 조회조차 하지 않는다.
if (import.meta.main) {
  const approved = Deno.args.length === 1 &&
    Deno.args[0] === "--verified-free-four";
  const key = approved ? Deno.env.get("GYMAN_TRIAL_KEY") : undefined;
  if (!await checkFixedDrafts(approved, key, console.log) && approved) {
    Deno.exitCode = 1;
  }
}
