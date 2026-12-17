// 격리된 웹 테스트에서만 실제 함수보다 먼저 로드한다. DB와 인증은 실제 로컬 요청을 사용한다.
// 외부 모델 대신 입력을 검사하고, 모델이 영문 코드를 돌려주는 경우를 의도적으로 재현한다.
const localFetch = globalThis.fetch;
globalThis.fetch = async (input, init) => {
  const url = new URL(input instanceof Request ? input.url : String(input));
  if (url.hostname !== "generativelanguage.googleapis.com") {
    return localFetch(input, init);
  }
  const request = JSON.parse(String(init?.body));
  const prompt = request.contents[0].parts[0].text as string;
  const line = prompt.split("\n").find((value) => value.startsWith("- 컨디션: "));
  const values: Record<string, string> = { "좋음": "good", "보통": "normal", "나쁨": "bad" };
  const label = line?.slice("- 컨디션: ".length) ?? "";
  const code = values[label];
  if (!code) return new Response("컨디션 한글 변환 누락", { status: 422 });
  return Response.json({
    candidates: [{ content: { parts: [{ text: "• 컨디션은 " + code + " 상태로 확인됨." }] } }],
  });
};
