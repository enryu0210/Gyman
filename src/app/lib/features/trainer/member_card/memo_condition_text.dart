/// 기존 AI 메모는 저장 내용을 수정하지 않고 읽을 때만 컨디션 코드를 보정한다.
/// 직접 쓴 메모나 영문 운동 이름까지 일괄 치환하지 않도록 컨디션 표기로 범위를 좁힌다.
final _conditionCode = RegExp(
  r'''(컨디션(?:은|이|을)?[ \t]*[:：=\-]?[ \t]*[([]?[ \t]*)[`*'"]*(good|normal|bad)(?![a-z0-9_]|[ \t-]+[a-z])[`*'"]*''',
  caseSensitive: false,
);

String localizeMemoConditions(String text) {
  const labels = {'good': '좋음', 'normal': '보통', 'bad': '나쁨'};
  return text.replaceAllMapped(_conditionCode, (match) {
    final label = labels[match[2]!.toLowerCase()];
    return label == null ? match[0]! : '${match[1]}$label';
  });
}
