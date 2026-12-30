import '../../domain/models/self_workout_log.dart';

const metrics = {
  'front': '스쿼트 정면 · 무릎 간격 변화 (%)',
  'side': '스쿼트 측면 · 정강이 대비 깊이 (%)',
  'bench': '벤치프레스 · 하단 팔꿈치 (°)',
  'lunge': '런지 · 앞 무릎 (°)',
  'deadlift': '데드리프트 · 시작 고관절 (°)',
};

class WorkoutPeriod {
  WorkoutPeriod(this.start);
  final DateTime start;
  int count = 0, flags = 0, manual = 0, measured = 0;
  final _values = <num>[];
  // 긴 세트 한 건이 짧은 세트 여러 건을 압도하지 않게 각 세트를 한 표로 본다.
  double? get median {
    if (_values.isEmpty) return null;
    final sorted = [..._values]..sort();
    final mid = sorted.length ~/ 2;
    return (sorted[mid] + sorted[sorted.length - 1 - mid]) / 2;
  }
}

List<WorkoutPeriod> periods(
  List<SelfWorkoutLog> logs,
  String exercise,
  DateTime today,
  bool monthly,
) {
  // 기록은 날짜만 가지므로 일광절약시간과 무관하게 달력 날짜로 집계한다.
  DateTime start(DateTime date, int offset) => DateTime.utc(
    date.year,
    date.month - (monthly ? offset : 0),
    monthly ? 1 : date.day - date.weekday + 1 - 7 * offset,
  );
  final result = List.generate(6, (i) => WorkoutPeriod(start(today, i)));
  final byDate = {for (final period in result) period.start: period};
  for (final log in logs) {
    final bucket = byDate[start(log.loggedAt, 0)];
    if (bucket == null) continue;
    for (final row in log.sets) {
      if (row['exercise'] != exercise) continue;
      bucket.count++;
      bucket.flags += row['flags'] as int;
      bucket.manual += row['manual'] as int;
      bucket.measured += row['measured'] as int;
      if (row['center'] is num) bucket._values.add(row['center'] as num);
    }
  }
  return result;
}
