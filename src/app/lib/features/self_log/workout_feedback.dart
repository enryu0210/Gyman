import '../../domain/models/self_workout_log.dart';

const _focus = {
  'front': '발 간격과 무릎 위치',
  'side': '최저점의 골반과 무릎 높이',
  'deadlift': '들기 시작할 때의 고관절 위치',
  'lunge': '앞발 위치와 앞 무릎 각도',
  'bench': '하단에서의 팔꿈치 위치',
};

// 일지는 날짜·생성 시각 내림차순이다. 같은 일지에서는 마지막 세트가 최신이다.
String workoutFeedback(List<SelfWorkoutLog> logs, String kind) {
  final rows = logs
      .expand((log) => log.sets.reversed)
      .where((r) => r['exercise'] == kind)
      .toList();
  if (rows.isEmpty) return '이 운동의 기록이 없어요.';
  final latest = rows.first;
  final focus = _focus[kind] ?? '관절 위치';
  final current = latest['center'];
  if (current is! num) return '최근 세트는 측정 보류예요. $focus 부분이 가리지 않게 다시 촬영해 보세요.';
  // 과거에 판정을 보류한 장면은 개인 기준을 정할 때 0으로 계산하지 않는다.
  final history =
      rows.skip(1).map((r) => r['center']).whereType<num>().take(5).toList()
        ..sort();
  if (history.length < 3) {
    return '최근 측정값 $current · 개인 비교까지 ${3 - history.length}세트가 더 필요해요. 같은 방향에서 $focus 부분을 확인하세요.';
  }
  final mid = history.length ~/ 2;
  final base = (history[mid] + history[history.length - 1 - mid]) / 2;
  final delta = current - base;
  final unit = kind == 'front' || kind == 'side' ? '%p' : '°';
  final change = delta == 0
      ? '같아요'
      : '${delta.abs().toStringAsFixed(1)}$unit ${delta > 0 ? "높아요" : "낮아요"}';
  final cue = latest['manual'] > 0
      ? '수동 확인 장면부터 원본과 대조하세요.'
      : latest['flags'] > 0
      ? '표시된 곳에서 $focus 부분을 비교하세요.'
      : '다음에도 같은 방향과 거리에서 촬영하세요.';
  return '최근 $current · 이전 ${history.length}세트 중앙값 $base와 비교해 $change. $cue';
}
