import 'dart:convert';

import 'posture_metrics.dart';

// 영상 모델의 17개 관절 중 정면의 두 선에 필요한 네 점만 잠시 사용한다.
// 어깨·골반 어느 한쪽이라도 불확실하면 숫자를 그리지 않는다.
PoseSnapshot? frontPhotoPose(String value) {
  final result = jsonDecode(value);
  if (result is! Map || result['status'] != 'ok') return null;
  final width = result['width'],
      height = result['height'],
      raw = result['points'];
  if (width is! int ||
      height is! int ||
      width < 120 ||
      height < 200 ||
      raw is! List ||
      raw.length != 4) {
    return null;
  }
  const names = [
    PoseLandmarkType.leftShoulder,
    PoseLandmarkType.rightShoulder,
    PoseLandmarkType.leftHip,
    PoseLandmarkType.rightHip,
  ];
  final points = <PoseLandmarkType, PoseKeypoint>{};
  for (final (i, name) in names.indexed) {
    final p = raw[i];
    if (p is! List ||
        p.length != 3 ||
        !p.every((v) => v is num && v.isFinite && v >= 0 && v <= 1)) {
      return null;
    }
    points[name] = PoseKeypoint(
      x: (p[0] as num).toDouble(),
      y: (p[1] as num).toDouble(),
      likelihood: (p[2] as num).toDouble(),
    );
  }
  final pose = PoseSnapshot(
    points: points,
    imageWidth: width,
    imageHeight: height,
  );
  final metrics = PostureMetricsCalculator.compute(pose);
  if (metrics.any((metric) => metric.valueDeg == null)) {
    return null;
  }
  return pose;
}
