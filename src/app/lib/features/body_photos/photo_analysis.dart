import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../domain/front_photo_pose.dart';
import '../../domain/models/body_assessment.dart';
import '../../domain/photo_comparison.dart';
import '../../domain/posture_metrics.dart';
import 'joint_comparison.dart';
import 'joint_editor.dart';
import 'photo_dialogs.dart';
import 'photo_repository.dart';
import 'photo_source_stub.dart'
    if (dart.library.js_interop) 'photo_source_web.dart';
import 'pose_lines.dart';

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
    Future<void> open(bool blind) async {
      if (data == null) return;
      await Navigator.push<void>(
        context,
        MaterialPageRoute(
          builder: (_) => _PhotoAnalysis(
            album: album,
            record: record,
            jpeg: data,
            blind: blind,
          ),
        ),
      );
      if (context.mounted) ref.invalidate(photoAlbum(album.memberId));
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        OutlinedButton.icon(
          onPressed: data == null ? null : () => open(false),
          icon: const Icon(Icons.accessibility_new_outlined),
          label: const Text('기준 사진 AI 참고선'),
        ),
        OutlinedButton.icon(
          onPressed: data == null ? null : () => open(true),
          icon: const Icon(Icons.touch_app_outlined),
          label: const Text('직접 표시 후 AI 비교'),
        ),
      ],
    );
  }
}

class _PhotoAnalysis extends ConsumerStatefulWidget {
  const _PhotoAnalysis({
    required this.album,
    required this.record,
    required this.jpeg,
    required this.blind,
  });
  final PhotoAlbum album;
  final BodyAssessment record;
  final Uint8List jpeg;
  final bool blind;
  @override
  ConsumerState<_PhotoAnalysis> createState() => _PhotoAnalysisState();
}

class _PhotoAnalysisState extends ConsumerState<_PhotoAnalysis> {
  final source = PhotoSource();
  PoseSnapshot? original, reference, adjusted;
  String? notice;
  bool busy = true;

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

  Future<bool> _allowed() async {
    final allowed = await ref
        .read(photoRepository)
        .mayAnalyze(widget.album, widget.record.id);
    if (!mounted) return false;
    if (!allowed) {
      notice = '동의 또는 담당 상태가 바뀌었습니다. 사진 목록을 새로고침해 주세요.';
    }
    return allowed;
  }

  Future<PoseSnapshot?> _editor(PoseSnapshot initial) =>
      Navigator.push<PoseSnapshot>(
        context,
        MaterialPageRoute(
          builder: (_) => JointEditor(jpeg: widget.jpeg, initial: initial),
        ),
      );

  Future<void> _analyze() async {
    try {
      if (!await _allowed()) return;
      if (widget.blind) {
        // 먼저 네 점을 확정해야 모델이 실행된다. 이전 결과나 기준선도 편집기에 넘기지 않는다.
        final empty = await emptyPose(widget.jpeg);
        if (!mounted) return;
        final marked = await _editor(empty);
        if (!mounted) return;
        if (marked == null) {
          Navigator.pop(context);
          return;
        }
        if (!await _allowed()) return;
        setState(() => reference = marked);
      }
      final result = frontPhotoPose(await source.read(widget.jpeg));
      if (!mounted || !await _allowed()) return;
      if (result == null) {
        notice =
            '측정 보류 · 휴대폰을 세로로 잡고 좌우 여백을 줄여 보세요. 정면으로 선 한 사람의 어깨와 양 발끝이 모두 보여야 합니다.';
        return;
      }
      if (reference != null &&
          (reference!.imageWidth != result.imageWidth ||
              reference!.imageHeight != result.imageHeight)) {
        notice = '사진 방향을 확인할 수 없어 비교를 보류했습니다.';
        return;
      }
      original = result;
    } catch (_) {
      notice = widget.blind && reference == null
          ? '기준 사진을 열지 못했습니다. 사진을 확인하고 다시 열어 주세요.'
          : '사진을 분석하지 못했습니다. 연결 상태를 확인한 뒤 다시 열어 주세요.';
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _edit() async {
    if (busy) return;
    setState(() => busy = true);
    try {
      if (!await _allowed()) return;
      final revised = await _editor(adjusted ?? original!);
      if (!mounted || !await _allowed()) return;
      if (revised != null && revised != original) adjusted = revised;
    } catch (_) {
      notice = '편집 권한을 확인하지 못했습니다. 다시 열어 주세요.';
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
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
              style: Theme.of(context).textTheme.labelLarge,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 12),
            if (busy) ...[
              const LinearProgressIndicator(),
              const SizedBox(height: 14),
              Text(
                widget.blind && reference == null
                    ? '직접 표시할 사진을 준비하고 있어요.'
                    : '동의 상태와 관절 위치를 확인하고 있어요.',
                textAlign: TextAlign.center,
              ),
            ] else if (notice != null)
              Text(notice!)
            else
              ..._result(context),
            const SizedBox(height: 12),
            Text(
              'RTMPose-S · 이 기기에서만 분석합니다. 수정한 점과 기준점은 화면을 닫으면 사라지고 회원에게 전송되지 않습니다.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
      ),
    );
  }

  List<Widget> _result(BuildContext context) {
    final pose = adjusted ?? original!;
    final theme = Theme.of(context);
    return [
      Center(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: (MediaQuery.sizeOf(context).height * 0.45).clamp(
              205.0,
              480.0,
            ),
            maxWidth: 550,
          ),
          child: AspectRatio(
            aspectRatio: pose.imageWidth / pose.imageHeight,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(14),
              child: InteractiveViewer(
                maxScale: 5,
                child: CustomPaint(
                  foregroundPainter: PoseLines(
                    pose,
                    underlay: adjusted == null ? reference : original,
                  ),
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
      const SizedBox(height: 8),
      Text(
        adjusted != null
            ? '실선 · 수정한 위치    점선 · AI 원본'
            : reference != null
            ? '실선 · AI 원본    점선 · 직접 표시한 위치'
            : '사진을 확대해 점 위치를 먼저 확인하세요.',
        style: theme.textTheme.bodySmall,
        textAlign: TextAlign.center,
      ),
      for (final metric in PostureMetricsCalculator.compute(pose))
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Row(
            children: [
              Icon(Icons.linear_scale, color: lineColor(metric.key)),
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
      FilledButton.icon(
        icon: const Icon(Icons.edit_outlined),
        label: const Text('관절 위치 수정'),
        onPressed: _edit,
      ),
      if (adjusted != null)
        TextButton(
          onPressed: () => setState(() => adjusted = null),
          child: const Text('AI 원본으로 되돌리기'),
        ),
      if (reference != null || adjusted != null)
        JointComparison(
          original: original!,
          other: reference ?? adjusted!,
          independent: reference != null,
        ),
      const Text(
        '사진의 수평선과 이루는 각도입니다. 옷이나 카메라 기울기에 따라 달라지므로 작은 차이로 변화를 판단하지 마세요.',
      ),
    ];
  }
}
