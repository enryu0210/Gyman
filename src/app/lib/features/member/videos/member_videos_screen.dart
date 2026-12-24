import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/util/date_format_ko.dart';
import '../../../core/widgets/async_state_views.dart';
import '../../../domain/models/class_video_mark.dart';
import 'member_videos_repository.dart';
import 'member_videos_providers.dart';

class MemberVideosScreen extends ConsumerStatefulWidget {
  const MemberVideosScreen({super.key});
  @override
  ConsumerState<MemberVideosScreen> createState() => _MemberVideosScreenState();
}

class _MemberVideosScreenState extends ConsumerState<MemberVideosScreen>
    with WidgetsBindingObserver {
  int _offset = 0;
  Timer? _timer;
  bool _visible = true;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // 다른 기기에서 공개를 취소했을 때 이미 열린 화면에 계속 남지 않게 한다.
    _timer = Timer.periodic(const Duration(seconds: 30), (_) {
      if (_visible && ModalRoute.of(context)?.isCurrent == true) _refresh();
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _visible = state == AppLifecycleState.resumed;
    if (_visible) _refresh();
  }

  Future<void> _refresh() async {
    try {
      final pending = ref.refresh(myVideosProvider(_offset).future);
      await pending;
    } catch (_) {
      /* 실패하면 아래 오류 화면에서 재시도한다. */
    }
  }

  @override
  Widget build(BuildContext context) {
    final result = ref.watch(myVideosProvider(_offset));
    return Scaffold(
      appBar: AppBar(
        title: const Text('내 수업 영상'),
        actions: [
          IconButton(
            tooltip: '새로고침',
            onPressed: _refresh,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: SafeArea(
        child: result.when(
          skipLoadingOnReload: false,
          skipError: false,
          loading: () => const AppLoadingView(),
          error: (_, _) => AppErrorView(
            message: '장면을 확인할 수 없어요. 다시 시도해 주세요.',
            onRetry: _refresh,
          ),
          data: (list) {
            if (list.isEmpty && _offset == 0) {
              return const AppEmptyView(
                icon: Icons.photo_library_outlined,
                title: '아직 받은 장면이 없어요',
                message: '트레이너가 확인한 장면과 피드백이 여기에 표시돼요.',
              );
            }
            return RefreshIndicator(
              onRefresh: _refresh,
              child: ListView(
                key: ValueKey(_offset),
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.fromLTRB(16, 6, 16, 24),
                children: [
                  Text(
                    '트레이너가 고른 장면',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                  const SizedBox(height: 12),
                  for (final item in list) _SceneCard(item),
                  if (list.isEmpty) const Text('마지막 장면까지 확인했어요.'),
                  Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    children: [
                      if (_offset > 0)
                        TextButton(
                          onPressed: () => setState(() => _offset -= 6),
                          child: const Text('최근 장면'),
                        ),
                      if (list.length == 6)
                        TextButton(
                          onPressed: () => setState(() => _offset += 6),
                          child: const Text('이전 장면'),
                        ),
                    ],
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}

class _SceneCard extends StatelessWidget {
  const _SceneCard(this.scene);
  final ApprovedScene scene;
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final part = scene.part;
    final caption = [
      formatKoreanDate(scene.date),
      scene.linked ? '수업' : '공개',
      ClassVideoMark.formatMs(scene.time),
      if (part != null) VideoMarkBodyParts.labelOf(part),
    ].join(' · ');
    return Card(
      clipBehavior: Clip.antiAlias,
      margin: const EdgeInsets.only(bottom: 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ColoredBox(
            color: Colors.black,
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.sizeOf(context).height * .46,
              ),
              child: Image.memory(
                scene.photo,
                fit: BoxFit.contain,
                semanticLabel: '승인된 수업 장면',
                errorBuilder: (_, _, _) => const Padding(
                  padding: EdgeInsets.all(24),
                  child: Text(
                    '사진을 표시할 수 없어요.',
                    style: TextStyle(color: Colors.white),
                  ),
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  caption,
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  scene.feedback,
                  style: theme.textTheme.titleMedium?.copyWith(height: 1.5),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
