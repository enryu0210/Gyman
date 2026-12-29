/// 담당 트레이너가 원본에서 초안을 만들고 승인한다. 회원은 별도 조회 화면에서 사진만 본다.
library;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../domain/models/class_video_mark.dart';
import 'add_video_mark_dialog.dart';
import 'class_video_player.dart';
import 'scene_review.dart';
import 'scene_source.dart';
import 'video_mark_providers.dart';

class ClassVideoPlayerPage extends ConsumerWidget {
  const ClassVideoPlayerPage({
    super.key,
    required this.videoId,
    required this.url,
    required this.title,
    this.canAnnotate = false,
  });

  /// 대상 영상 (class_videos.id) — 마킹 조회 키.
  final String videoId;

  /// 단기 서명 URL(호출 측이 발급해 전달).
  final String url;

  final String title;

  /// 트레이너 시점이면 true — 코멘트 추가·삭제 UI 노출.
  final bool canAnnotate;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // 재생 화면에서 삭제해도 요청이 끝날 때까지 제어기의 상태를 유지한다.
    ref.watch(videoMarkControllerProvider);
    // 마킹은 부가 정보라 로딩·에러로 재생을 막지 않는다 — 실패해도 영상은 나온다.
    final result = ref.watch(marksForVideoProvider(videoId));
    final marks = result.asData?.value ?? const [];

    return ClassVideoPlayer(
      url: url,
      title: title,
      marks: marks,
      loadFailed: result.hasError,
      onRetry: () => ref.invalidate(marksForVideoProvider(videoId)),
      onAnalyze: canAnnotate && hasPoseAnalysis
          ? () => _analyze(context)
          : null,
      onEdit: canAnnotate
          ? (mark) => _addMark(context, mark.position, original: mark)
          : null,
      onPublish: (mark) => _publish(context, ref, mark),
      canPublish: canAnnotate && kIsWeb,
      onAddMarkAt: canAnnotate ? (pos) => _addMark(context, pos) : null,
      onDeleteMark: canAnnotate
          ? (mark) => _deleteMark(context, ref, mark)
          : null,
    );
  }

  /// 선택을 취소하면 자동 분석 결과를 저장하지 않는다.
  Future<void> _analyze(BuildContext context) async {
    // 촬영 방향마다 관절점의 의미가 달라서 트레이너가 구도를 먼저 지정한다.
    final exercise = await showDialog<VideoExercise>(
      context: context,
      builder: (context) => SimpleDialog(
        title: const Text('운동과 촬영 방향'),
        children: [
          for (final option in VideoExercise.values)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(context, option),
              child: Text(option.title),
            ),
          const Padding(
            padding: EdgeInsets.all(16),
            child: Text(
              '한 사람만 보이는 영상을 선택하세요. 표시된 기준은 영상 검토용이며 안전 판정이 아니에요. 바벨 위치는 측정하지 않아요.',
            ),
          ),
        ],
      ),
    );
    if (exercise == null || !context.mounted) return;
    final choice = await Navigator.push<SceneCandidate>(
      context,
      MaterialPageRoute(
        builder: (_) =>
            SceneReview(url: url, videoId: videoId, exercise: exercise),
      ),
    );
    if (choice == null || !context.mounted) return;
    await _addMark(
      context,
      Duration(milliseconds: choice.time),
      candidate: choice,
    );
  }

  Future<void> _publish(
    BuildContext context,
    WidgetRef ref,
    ClassVideoMark mark,
  ) async {
    if (!mark.published && (!canAnnotate || !kIsWeb)) return;
    // 이전 저장 안내가 미리보기의 승인 버튼과 겹치지 않게 한다.
    ScaffoldMessenger.of(context).removeCurrentSnackBar();
    final repo = ref.read(videoMarkRepositoryProvider);
    String message;
    try {
      if (mark.published) {
        await repo.withdraw(mark.id);
        message = '공개를 취소했어요. 초안은 남아 있습니다.';
      } else {
        final frame = await Navigator.push<String>(
          context,
          MaterialPageRoute(
            builder: (_) => SceneReview(url: url, mark: mark),
          ),
        );
        if (frame == null || !context.mounted) return;
        await repo.approve(mark, frame);
        message = '회원에게 이 장면과 피드백을 공개했어요.';
      }
    } catch (_) {
      message = '변경하지 못했어요. 회원 가입과 동의 상태, 최신 초안을 확인해 주세요.';
    }
    if (!context.mounted) return;
    ref.invalidate(marksForVideoProvider(videoId));
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<bool> _addMark(
    BuildContext context,
    Duration position, {
    ClassVideoMark? original,
    SceneCandidate? candidate,
  }) async {
    final ok = await showAddVideoMarkDialog(
      context,
      videoId: videoId,
      position: position,
      original: original,
      suggestion: candidate?.suggestion,
      part: candidate?.part,
    );
    if (ok == true && context.mounted) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(const SnackBar(content: Text('비공개 초안을 저장했어요.')));
    }
    return ok == true;
  }

  /// 마킹 삭제 — 되돌릴 수 없으므로 확인을 받는다.
  Future<void> _deleteMark(
    BuildContext context,
    WidgetRef ref,
    ClassVideoMark mark,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('코멘트 삭제'),
        content: Text('${mark.timeLabel} 지점의 코멘트를 삭제하시겠습니까?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('취소'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(ctx).colorScheme.error,
              foregroundColor: Theme.of(ctx).colorScheme.onError,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('삭제'),
          ),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return;

    await ref
        .read(videoMarkControllerProvider.notifier)
        .delete(id: mark.id, videoId: videoId);

    if (!context.mounted) return;
    final state = ref.read(videoMarkControllerProvider);
    final err = state.error;
    final msg = !state.hasError
        ? '삭제했습니다.'
        : (err is StateError ? err.message : '삭제에 실패했습니다.');
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(msg)));
  }
}
