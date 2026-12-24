import 'package:flutter/material.dart';

import '../../domain/photo_joints.dart';
import '../../domain/posture_metrics.dart';
import 'pose_lines.dart';

// 먼저 표시한 기준점과 비교한 값은 이후 수정으로 바꾸지 않는다.
class JointComparison extends StatelessWidget {
  const JointComparison({
    super.key,
    required this.original,
    required this.other,
    required this.independent,
  });
  final PoseSnapshot original, other;
  final bool independent;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final delta = JointDifference(original, other);
    return Card(
      margin: const EdgeInsets.symmetric(vertical: 10),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              independent ? '먼저 찍은 기준점과 AI 차이' : 'AI 원본에서 옮긴 거리',
              style: theme.textTheme.titleMedium,
            ),
            const SizedBox(height: 5),
            Text(
              '평균 ${delta.meanPixels.toStringAsFixed(1)}px  ·  사진 높이의 ${delta.heightPercent.toStringAsFixed(2)}%',
              style: theme.textTheme.bodyMedium,
            ),
            const Divider(),
            for (final key in jointOrder)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: Row(
                  children: [
                    Expanded(child: Text(key.title)),
                    Text('${delta.pixels(key).toStringAsFixed(1)}px'),
                  ],
                ),
              ),
            const Divider(),
            for (final key in PostureMetricKey.values)
              Row(
                children: [
                  Icon(Icons.linear_scale, size: 20, color: lineColor(key)),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      key == PostureMetricKey.shoulderTilt
                          ? '어깨선 각도 차이'
                          : '골반선 각도 차이',
                    ),
                  ),
                  Text('${delta.tiltGap(key).toStringAsFixed(1)}°'),
                ],
              ),
            const SizedBox(height: 6),
            Text(
              independent
                  ? '처음 표시한 네 점으로 계산합니다. AI 점을 고쳐도 이 값은 그대로입니다.'
                  : '수정 전후의 차이입니다. 모델 정확도는 AI를 보기 전에 따로 찍은 기준점으로 확인하세요.',
              style: theme.textTheme.bodySmall,
            ),
          ],
        ),
      ),
    );
  }
}
