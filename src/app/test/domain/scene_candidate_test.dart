import 'package:flutter_test/flutter_test.dart';
import 'package:gyman/features/videos/scene_review.dart';

void main() {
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
