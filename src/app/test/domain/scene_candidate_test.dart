import 'package:flutter_test/flutter_test.dart';
import 'package:gyman/features/videos/scene_review.dart';

void main() {
  test('움직임만 포착한 후보는 자세 판정이나 회원 초안으로 표시하지 않는다', () {
    for (final entry in {
      'benchMotion': '움직임 확인',
      'deadlift': '상승 후보',
    }.entries) {
      final item = SceneCandidate({
        'kind': entry.key,
        'time': 500,
        'thumb': '',
        'guidance': '수동 확인',
        'draft': '검토 전 문구',
      });
      expect(item.label, contains(entry.value));
      expect(item.suggestion, isNull);
      expect(item.measured, isNull);
    }
  });

  test('운동 선택 코드와 검토 문구를 분리한다', () {
    expect(VideoExercise.values.map((e) => e.code), [-1, -2, -3, -4, -5]);
    for (final kind in ['deadlift', 'lunge', 'bench']) {
      final item = SceneCandidate({
        'kind': kind,
        'thumb': '',
        'time': 1000,
        'target': '코치 전용 기준',
        'draft': '검토 문구',
      });
      expect(item.label, isNot(contains('스쿼트')));
      expect(item.target, '코치 전용 기준');
      expect(item.suggestion, '검토 문구');
    }
  });

  test('코치용 비교 결과와 재촬영 안내는 회원 초안에서 제외한다', () {
    final row = {
      'time': 800,
      'kind': 'knees',
      'thumb': '',
      'detail': '하강',
      'trend': '처음과 마지막 비교',
      'draft': '무릎 방향을 확인해 보세요.',
    };
    final candidate = SceneCandidate(row);
    expect(candidate.suggestion, row['draft']);
    expect(candidate.part, 'knee');
    expect(candidate.trend, row['trend']);
    expect(SceneCandidate({...row, 'guidance': '재촬영'}).suggestion, isNull);
  });
}
