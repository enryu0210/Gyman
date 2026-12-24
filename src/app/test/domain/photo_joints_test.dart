import 'package:flutter_test/flutter_test.dart';
import 'package:gyman/domain/photo_joints.dart';
import 'package:gyman/domain/posture_metrics.dart';

const empty = PoseSnapshot(points: {}, imageWidth: 300, imageHeight: 600);
final right = jointOrder.first;

JointDraft reference() {
  final draft = JointDraft(empty);
  for (final (i, key) in jointOrder.indexed) {
    draft.place(key, i.isEven ? 0.3 : 0.7, i < 2 ? 0.2 : 0.6);
  }
  return draft;
}

void main() {
  test('기준점을 모두 표시해야 확정할 수 있고 원본 좌표는 유지한다', () {
    final annotated = reference().current;
    expect(empty.points, isEmpty);
    final edit = JointDraft(annotated);
    expect(edit.issue, isNull);
    edit.place(right, 0.35, 0.25);
    expect(annotated[right]!.x, 0.3);
    expect(edit.current[right]!.x, 0.35);
    edit.undo();
    expect(edit.current, same(annotated));
    final draft = reference();
    draft.reset();
    expect(draft.complete, isFalse);
    draft.undo();
    expect(draft.complete, isTrue);
  });
  test('정면 좌우가 뒤집히거나 간격이 좁거나 어깨가 골반 아래면 확정하지 않는다', () {
    final edit = reference();
    for (final (x, y) in [(0.9, 0.2), (0.66, 0.2), (0.3, 0.7)]) {
      edit.place(right, x, y);
      expect(edit.issue, isNotNull);
    }
    edit.place(right, 0.3, 0.2);
    expect(edit.issue, isNull);
  });
  test('사진 밖과 유효하지 않은 값은 편집 이력에 남지 않는다', () {
    final edit = JointDraft(empty);
    for (final x in [double.nan, double.infinity, -0.1, 1.01]) {
      edit.place(right, x, 0.5);
      edit.place(right, 0.5, x);
    }
    expect(edit.canUndo, isFalse);
    expect(edit.complete, isFalse);
  });
  test('원본에서 가로 3 세로 4픽셀 차이는 5픽셀이고 네 점 평균은 1.25픽셀이다', () {
    final initial = reference().current;
    final revised = JointDraft(initial)..place(right, 0.31, 0.2 + 4 / 600);
    final delta = JointDifference(initial, revised.current);
    expect(delta.pixels(right), closeTo(5, 1e-8));
    expect(delta.meanPixels, closeTo(1.25, 1e-8));
    expect(delta.heightPercent, closeTo(1.25 / 6, 1e-8));
    expect(delta.tiltGap(PostureMetricKey.pelvisTilt), 0);
    revised.place(right, 0.24, 0.21);
    expect(delta.meanPixels, closeTo(1.25, 1e-8));
  });
  test('기울기 크기가 같아도 높은 쪽이 반대면 각도 차이가 있다', () {
    final pose = reference();
    pose.place(right, 0.3, 0.22);
    final first = pose.current;
    pose.place(right, 0.3, 0.18);
    final delta = JointDifference(first, pose.current);
    expect(
      delta.tiltGap(PostureMetricKey.shoulderTilt),
      closeTo(11.421, 0.001),
    );
  });
  test('불완전한 기준점과 크기가 다른 사진은 대조하지 않는다', () {
    final valid = reference().current;
    expect(() => JointDifference(valid, empty), throwsArgumentError);
    final mismatch = PoseSnapshot(
      points: valid.points,
      imageWidth: 600,
      imageHeight: 300,
    );
    expect(() => JointDifference(valid, mismatch), throwsArgumentError);
  });
}
