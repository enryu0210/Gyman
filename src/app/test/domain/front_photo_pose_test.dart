import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:gyman/domain/front_photo_pose.dart';
import 'package:gyman/domain/posture_metrics.dart';

String response(List<num> point) => jsonEncode({
  'status': 'ok',
  'width': 300,
  'height': 600,
  'points': [
    point,
    [0.3, 0.3, 0.8],
    [0.6, 0.55, 0.8],
    [0.4, 0.55, 0.8],
  ],
});

void main() {
  test('세로 사진 픽셀 비율을 복원하고 골반의 수평과 결측을 구분한다', () {
    final pose = frontPhotoPose(response([0.7, 0.28, 0.9]))!;
    final metrics = PostureMetricsCalculator.compute(pose);
    expect(metrics.first.valueDeg, closeTo(5.71, 0.01));
    expect(metrics.last.valueDeg, 0);
  });
  test('약한 점, 경계 밖 좌표, 겹친 관절은 수치를 제공하지 않는다', () {
    for (final p in [
      [0.7, 0.3, 0.2],
      [1.1, 0.3, 0.8],
      [0.3, 0.3, 0.8],
    ]) {
      expect(frontPhotoPose(response(p)), isNull);
    }
  });
  test('다중 인물, 재촬영, 불완전한 결과는 화면에 그리지 않는다', () {
    for (final status in ['multiple', 'retry', 'ok']) {
      expect(frontPhotoPose(jsonEncode({'status': status})), isNull);
    }
  });
}
