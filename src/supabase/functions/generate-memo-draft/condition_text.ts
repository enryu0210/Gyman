// 수업 입력 화면과 같은 세 값만 번역한다. 예전 자유 입력과 운동 이름은 원문을 보존한다.
export function conditionInKorean(value: string | null | undefined): string {
  const text = value?.trim() ?? "";
  switch (text.toLowerCase()) {
    case "good": return "좋음";
    case "normal": return "보통";
    case "bad": return "나쁨";
    default: return text;
  }
}

// 한국어로 요청해도 모델이 코드로 돌려줄 수 있다. 이름 복원 전에 컨디션 표기만 보정한다.
// 'Good morning'처럼 뒤에 영문 단어가 이어지면 운동 이름일 수 있어 바꾸지 않는다.
const conditionCode = /(컨디션(?:은|이|을)?[ \t]*[:：=\-]?[ \t]*[([]?[ \t]*)[`*'"]*(good|normal|bad)(?![a-z0-9_]|[ \t-]+[a-z])[`*'"]*/gi;

export function localizeMemoConditions(text: string): string {
  return text.replace(conditionCode, (_, label: string, code: string) =>
    label + conditionInKorean(code)
  );
}
