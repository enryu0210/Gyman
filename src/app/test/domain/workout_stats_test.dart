import 'package:flutter_test/flutter_test.dart';
import 'package:gyman/domain/models/self_workout_log.dart';
import 'package:gyman/features/self_log/workout_stats.dart';

void main() {
  final now = DateTime(2027, 1, 3);
  SelfWorkoutLog log(DateTime date, num? value, {String exercise = 'front'}) =>
      SelfWorkoutLog(
        id: 'a',
        memberId: 'm',
        loggedAt: date,
        createdAt: now,
        sets: [
          {
            'exercise': exercise,
            'center': value,
            'manual': value == null ? 1 : 0,
            'flags': 0,
            'measured': value == null ? 0 : 1,
          },
        ],
      );
  final logs = [
    log(now, 20),
    log(DateTime(2026, 12, 28), 30),
    log(now, 100, exercise: 'side'),
    log(now, null),
    log(DateTime(2026, 11), null),
  ];
  test('연말 월요일부터 일요일까지 같은 주에 방향별로 집계한다', () {
    final data = periods(logs, 'front', now, false);
    expect(data.first.median, 25);
    expect(data.first.manual, 1);
    expect(data.first.count, 3);
    expect(data[1].count, 0);
  });
  test('월별 경계와 측정 보류를 구분한다', () {
    final data = periods(logs, 'front', now, true);
    expect(data.map((e) => e.median), [20, 30, null, null, null, null]);
    expect(data[2].count, 1);
    expect(data[3].count, 0);
  });
}
