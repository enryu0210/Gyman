import 'package:flutter/material.dart';

import '../../domain/posture_metrics.dart';

Color lineColor(PostureMetricKey key) => key == PostureMetricKey.shoulderTilt
    ? const Color(0xFF0086BC)
    : const Color(0xFFD05B00);

// 화면 확대와 원본 좌표를 분리해, 확대해도 점과 터치 영역이 함께 커지지 않게 한다.
class PoseLines extends CustomPainter {
  const PoseLines(this.pose, {this.rect, this.active, this.underlay});
  final PoseSnapshot pose;
  final Rect? rect;
  final PoseLandmarkType? active;
  final PoseSnapshot? underlay;

  static Offset position(PoseKeypoint point, Rect area) => Offset(
    area.left + point.x * area.width,
    area.top + point.y * area.height,
  );

  @override
  void paint(Canvas canvas, Size size) {
    final area = rect ?? Offset.zero & size;
    if (underlay != null) _draw(canvas, area, underlay!, ghost: true);
    _draw(canvas, area, pose, ghost: false);
  }

  void _draw(
    Canvas canvas,
    Rect area,
    PoseSnapshot snapshot, {
    required bool ghost,
  }) {
    for (final metric in PostureMetricKey.values) {
      final keys = [metric.leftPoint, metric.rightPoint];
      final points = {
        for (final key in keys)
          if (snapshot[key] != null) key: position(snapshot[key]!, area),
      };
      if (points.isEmpty) continue;
      final paint = Paint()..strokeCap = StrokeCap.round;
      // 밝은 운동복과 어두운 배경 양쪽에서 구분할 수 있도록 테두리를 그린다.
      for (final edge in [true, false]) {
        paint.color = edge
            ? Colors.white
            : ghost
            ? const Color(0xFF444951)
            : lineColor(metric);
        paint.strokeWidth = edge ? 4.8 : 2.4;
        if (points.length == 2) {
          final start = points.values.first, end = points.values.last;
          if (ghost) {
            final length = (end - start).distance;
            for (double d = 0; d < length; d += 9) {
              canvas.drawLine(
                Offset.lerp(start, end, d / length)!,
                Offset.lerp(start, end, ((d + 4) / length).clamp(0, 1))!,
                paint,
              );
            }
          } else {
            canvas.drawLine(start, end, paint);
          }
        }
        for (final point in points.values) {
          canvas.drawCircle(point, edge ? 6 : 4, paint);
        }
      }
      if (!ghost && points.containsKey(active)) {
        final ring = Paint()
          ..style = PaintingStyle.stroke
          ..color = Colors.black87
          ..strokeWidth = 4;
        canvas.drawCircle(points[active]!, 12, ring);
        canvas.drawCircle(
          points[active]!,
          12,
          ring
            ..color = const Color(0xFFD5FF00)
            ..strokeWidth = 2.4,
        );
      }
    }
  }

  @override
  bool shouldRepaint(PoseLines old) =>
      old.pose != pose ||
      old.rect != rect ||
      old.active != active ||
      old.underlay != underlay;
}
