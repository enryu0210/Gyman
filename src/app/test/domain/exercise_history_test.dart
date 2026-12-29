import 'package:flutter_test/flutter_test.dart';
import 'package:gyman/features/videos/exercise_history.dart';

void main() {
  test('자동 인식이 보류돼도 코치가 직접 측정한 값은 비교한다', () {
    final row = <String, dynamic>{
      'video_id': 'manual',
      'corrected': 85,
      'measured': null,
      'verdict': 'inside',
    };
    expect(chartRows([row]), [row]);
  });
  test('개인 목표는 경계를 포함하고 미측정값은 보류한다', () {
    const goal = ExerciseGoal(-10, 5);
    expect(goal.assess(null), 'unknown');
    expect(goal.assess(-10), 'inside');
    expect(goal.assess(6), 'outside');
    expect(goal.distance(6), 1);
    expect(goal.distance(-15), 5);
    expect(goal.distance(3), 0);
    expect(ExerciseGoal.parse('-1', '40', 'lunge'), isNull);
    expect(ExerciseGoal.parse('NaN', '40', 'side'), isNull);
    expect(ExerciseGoal.parse('90', '40', 'bench'), isNull);
  });
  test('그래프는 최근 정정과 보류를 반영하고 영상 순으로 정렬한다', () {
    ExerciseRow row(String id, int n, String verdict) => {
      'video_id': id,
      'filmed': '2026-01-0$n',
      'measured': n,
      'verdict': verdict,
    };
    final result = chartRows([
      row('a', 1, 'unknown'),
      row('b', 4, 'inside'),
      row('c', 2, 'outside'),
      row('b', 4, 'outside'),
      row('a', 1, 'inside'),
    ]);
    expect(result.map((r) => r['video_id']), ['c', 'b']);
    expect(result.last['verdict'], 'inside');
  });
}
