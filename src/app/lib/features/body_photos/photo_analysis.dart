import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../domain/front_photo_pose.dart';
import '../../domain/models/body_assessment.dart';
import '../../domain/photo_comparison.dart';
import '../../domain/posture_metrics.dart';
import 'photo_dialogs.dart';
import 'photo_repository.dart';
import 'photo_source_stub.dart'
    if (dart.library.js_interop) 'photo_source_web.dart';

class PhotoAnalysisButton extends ConsumerWidget {
  const PhotoAnalysisButton({
    super.key,
    required this.album,
    required this.record,
  });
  final PhotoAlbum album;
  final BodyAssessment record;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final data = ref
        .watch(photoBytes(record.photos[BodyPhotoView.front]!))
        .asData
        ?.value;
    return OutlinedButton.icon(
      icon: const Icon(Icons.accessibility_new_outlined),
      label: const Text('기준 사진 AI 참고선'),
      onPressed: data == null
          ? null
          : () async {
              await Navigator.push<void>(
                context,
                MaterialPageRoute(
                  builder: (_) =>
                      _PhotoAnalysis(album: album, record: record, jpeg: data),
                ),
              );
              if (context.mounted) ref.invalidate(photoAlbum(album.memberId));
            },
    );
  }
}

class _PhotoAnalysis extends ConsumerStatefulWidget {
  const _PhotoAnalysis({
    required this.album,
    required this.record,
    required this.jpeg,
  });
  final PhotoAlbum album;
  final BodyAssessment record;
  final Uint8List jpeg;
  @override
  ConsumerState<_PhotoAnalysis> createState() => _PhotoAnalysisState();
}

class _PhotoAnalysisState extends ConsumerState<_PhotoAnalysis> {
  final source = PhotoSource();
  PoseSnapshot? pose;
  String? notice;
  bool busy = false;

  @override
  void dispose() {
    source.cancel();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    _analyze();
  }

  Future<void> _analyze() async {
    if (busy) return;
    busy = true;
    const denied = '동의 또는 담당 상태가 바뀌었습니다. 사진 목록을 새로고침해 주세요.';
    final repo = ref.read(photoRepository);
    try {
      if (!await repo.mayAnalyze(widget.album, widget.record.id)) {
        notice = denied;
        return;
      }
      if (!mounted) return;
      final result = frontPhotoPose(await source.read(widget.jpeg));
      if (!mounted) return;
      // 연산 중 동의가 바뀌면 결과를 화면에 그리지 않는다.
      if (!await repo.mayAnalyze(widget.album, widget.record.id)) {
        notice = denied;
        return;
      }
      if (result == null) {
        notice =
            '측정 보류 · 휴대폰을 세로로 잡고 좌우 여백을 줄여 보세요. 정면으로 선 한 사람의 어깨와 양 발끝이 모두 보여야 합니다.';
        return;
      }
      pose = result;
    } catch (_) {
      notice = '사진을 분석하지 못했습니다. 연결 상태를 확인한 뒤 다시 열어 주세요.';
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final snapshot = pose;
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          tooltip: '참고선 닫기',
          icon: const Icon(Icons.close),
          onPressed: () => Navigator.pop(context),
        ),
        title: const Text('정면 AI 참고선'),
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
          children: [
            Text(
              '${photoDate(photoDay(widget.record.assessedAt))}  ·  트레이너 전용 시제품',
              style: theme.textTheme.labelLarge,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 12),
            if (busy) ...[
              const LinearProgressIndicator(),
              const SizedBox(height: 16),
              const Text(
                '이 기기에서 어깨와 골반 위치를 찾는 중입니다.',
                textAlign: TextAlign.center,
              ),
            ] else if (snapshot != null) ...[
              Center(
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    maxHeight: (MediaQuery.sizeOf(context).height * 0.51).clamp(
                      240.0,
                      510.0,
                    ),
                    maxWidth: 550,
                  ),
                  child: AspectRatio(
                    aspectRatio: snapshot.imageWidth / snapshot.imageHeight,
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(14),
                      child: InteractiveViewer(
                        maxScale: 4,
                        child: CustomPaint(
                          foregroundPainter: _PoseLines(snapshot),
                          child: Image.memory(
                            widget.jpeg,
                            fit: BoxFit.fill,
                            semanticLabel: '어깨선과 골반선 위치',
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              for (final metric in PostureMetricsCalculator.compute(snapshot))
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 5),
                  child: Row(
                    children: [
                      Icon(Icons.linear_scale, color: _lineColor(metric.key)),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          metric.key == PostureMetricKey.shoulderTilt
                              ? '어깨선 기울기'
                              : '골반선 기울기',
                        ),
                      ),
                      Text(
                        '${metric.valueDeg!.toStringAsFixed(1)}°',
                        style: theme.textTheme.titleMedium,
                      ),
                    ],
                  ),
                ),
              const Divider(),
              const Text(
                '사진의 수평선과 이루는 각도입니다. 확대해 점 위치를 먼저 확인하세요. 옷이나 카메라 기울기에 따라 달라지므로 작은 차이로 변화를 판단하지 마세요.',
              ),
            ] else
              Text(notice!, style: theme.textTheme.titleMedium),
            const SizedBox(height: 12),
            Text(
              'RTMPose-S · 기기 안에서만 분석합니다. 참고선과 수치는 저장하거나 회원에게 보내지 않습니다.',
              style: theme.textTheme.bodySmall,
            ),
          ],
        ),
      ),
    );
  }
}

Color _lineColor(PostureMetricKey key) => key == PostureMetricKey.shoulderTilt
    ? const Color(0xFF0086BC)
    : const Color(0xFFD05B00);

class _PoseLines extends CustomPainter {
  const _PoseLines(this.pose);
  final PoseSnapshot pose;

  @override
  void paint(Canvas canvas, Size size) {
    Offset point(PoseLandmarkType key) =>
        Offset(pose[key]!.x * size.width, pose[key]!.y * size.height);
    for (final metric in PostureMetricKey.values) {
      final start = point(metric.leftPoint), end = point(metric.rightPoint);
      final paint = Paint()..strokeCap = StrokeCap.round;
      // 의류 색상과 겹쳐도 두 점이 구분되도록 흰색 테두리를 먼저 그린다.
      for (final border in [true, false]) {
        paint.color = border ? Colors.white : _lineColor(metric);
        paint.strokeWidth = border ? 5 : 2.6;
        canvas.drawLine(start, end, paint);
        canvas.drawCircle(start, border ? 5 : 3.5, paint);
        canvas.drawCircle(end, border ? 5 : 3.5, paint);
      }
    }
  }

  @override
  bool shouldRepaint(_PoseLines oldDelegate) => oldDelegate.pose != pose;
}
