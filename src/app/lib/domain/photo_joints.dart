import 'dart:math' as math;

import 'posture_metrics.dart';

// 정면을 마주 본 순서로 제시한다. 사진의 왼쪽은 회원의 오른쪽이다.
const jointOrder = [
  PoseLandmarkType.rightShoulder,
  PoseLandmarkType.leftShoulder,
  PoseLandmarkType.rightHip,
  PoseLandmarkType.leftHip,
];

extension JointTitle on PoseLandmarkType {
  String get title => switch (this) {
    PoseLandmarkType.rightShoulder => '오른 어깨',
    PoseLandmarkType.leftShoulder => '왼 어깨',
    PoseLandmarkType.rightHip => '오른 골반',
    PoseLandmarkType.leftHip => '왼 골반',
  };
}

// 직접 표시한 점과 모델의 원본은 섞지 않는다. 편집기는 확정한 사본만 화면으로 돌려준다.
class JointDraft {
  JointDraft(this.initial) : current = initial;

  final PoseSnapshot initial;
  PoseSnapshot current;
  final _undo = <PoseSnapshot>[];

  bool get canUndo => _undo.isNotEmpty;
  bool get complete => jointOrder.every((key) => current[key] != null);

  void place(PoseLandmarkType key, double x, double y) {
    if (!x.isFinite || !y.isFinite || x < 0 || x > 1 || y < 0 || y > 1) return;
    if (current[key]?.x == x && current[key]?.y == y) return;
    _undo.add(current);
    if (_undo.length > 50) _undo.removeAt(0);
    current = PoseSnapshot(
      imageWidth: initial.imageWidth,
      imageHeight: initial.imageHeight,
      points: Map.unmodifiable({
        ...current.points,
        key: PoseKeypoint(x: x, y: y),
      }),
    );
  }

  void undo() {
    if (canUndo) current = _undo.removeLast();
  }

  void reset() {
    if (current == initial) return;
    _undo.add(current);
    current = initial;
  }

  String? get issue {
    if (!complete) return '양쪽 어깨와 골반을 모두 표시해 주세요.';
    for (final key in PostureMetricKey.values) {
      final left = current[key.leftPoint]!, right = current[key.rightPoint]!;
      if (left.x <= right.x) return '회원의 오른쪽을 화면 왼쪽에 표시해 주세요.';
      if (left.x - right.x < PostureMetricsCalculator.minSeparationRatio) {
        return '두 점이 너무 가깝습니다. 정면 사진인지 확인해 주세요.';
      }
    }
    if (current[PoseLandmarkType.leftShoulder]!.y >=
            current[PoseLandmarkType.leftHip]!.y ||
        current[PoseLandmarkType.rightShoulder]!.y >=
            current[PoseLandmarkType.rightHip]!.y) {
      return '어깨가 골반보다 위에 오도록 확인해 주세요.';
    }
    return null;
  }
}

// 좌표는 원본 크기로 환산한다. 화면을 확대하거나 가로로 돌려도 오차는 변하지 않는다.
class JointDifference {
  JointDifference(this.estimate, this.reference) {
    if (estimate.imageWidth != reference.imageWidth ||
        estimate.imageHeight != reference.imageHeight ||
        estimate.imageWidth <= 0 ||
        estimate.imageHeight <= 0 ||
        jointOrder.any(
          (key) => estimate[key] == null || reference[key] == null,
        )) {
      throw ArgumentError('같은 사진에서 네 점을 모두 표시해야 합니다.');
    }
  }

  final PoseSnapshot estimate, reference;

  double pixels(PoseLandmarkType key) {
    final a = estimate[key]!, b = reference[key]!;
    final dx = (a.x - b.x) * estimate.imageWidth;
    final dy = (a.y - b.y) * estimate.imageHeight;
    return math.sqrt(dx * dx + dy * dy);
  }

  double get meanPixels =>
      jointOrder.map(pixels).reduce((a, b) => a + b) / jointOrder.length;
  double get heightPercent => meanPixels / estimate.imageHeight * 100;

  // 서로 다른 쪽이 높은 두 선은 같은 기울기 크기라도 방향 차이가 있다.
  double tiltGap(PostureMetricKey key) {
    double angle(PoseSnapshot pose) {
      final a = pose[key.leftPoint]!, b = pose[key.rightPoint]!;
      return math.atan2(
            (b.y - a.y) * pose.imageHeight,
            (a.x - b.x) * pose.imageWidth,
          ) *
          180 /
          math.pi;
    }

    final difference = (angle(estimate) - angle(reference)).abs() % 180;
    return math.min(difference, 180 - difference);
  }
}
