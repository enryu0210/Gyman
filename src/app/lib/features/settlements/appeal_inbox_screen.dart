import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/widgets/async_state_views.dart';
import '../auth/auth_providers.dart';
import 'appeal_card.dart';
import 'appeal_repository.dart';

class AppealInboxScreen extends ConsumerStatefulWidget {
  const AppealInboxScreen({super.key});
  @override
  ConsumerState<AppealInboxScreen> createState() => _AppealInboxState();
}

class _AppealInboxState extends ConsumerState<AppealInboxScreen> {
  bool pending = true;

  void _refresh() {
    ref.invalidate(appealInboxProvider);
    ref.invalidate(pendingAppealCountProvider);
  }

  @override
  Widget build(BuildContext context) {
    if (ref.watch(managementScopeProvider)?.centerId == null) {
      return const Scaffold(body: AppLoadingView());
    }
    return Scaffold(
      appBar: AppBar(
        title: const Text('정산 이의 제기함'),
        actions: [
          IconButton(
            tooltip: '이의 새로고침',
            onPressed: _refresh,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: SafeArea(
        child: ref
            .watch(appealInboxProvider)
            .when(
              skipLoadingOnRefresh: false,
              loading: () => const AppLoadingView(),
              error: (_, _) => AppErrorView(
                message: '정산 이의를 불러오지 못했습니다.',
                onRetry: _refresh,
              ),
              data: (entries) {
                final waiting = entries.where((a) => a.pending).length;
                final visible = entries
                    .where((a) => a.pending == pending)
                    .toList();
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Padding(
                      padding: const EdgeInsets.all(16),
                      child: SegmentedButton<bool>(
                        showSelectedIcon: false,
                        segments: [
                          ButtonSegment(
                            value: true,
                            label: Text('답변 대기 $waiting'),
                          ),
                          ButtonSegment(
                            value: false,
                            label: Text('답변 완료 ${entries.length - waiting}'),
                          ),
                        ],
                        selected: {pending},
                        onSelectionChanged: (s) =>
                            setState(() => pending = s.single),
                      ),
                    ),
                    Expanded(
                      child: visible.isEmpty
                          ? AppEmptyView(
                              icon: Icons.mark_email_read_outlined,
                              message: pending
                                  ? '답변을 기다리는 이의가 없습니다.'
                                  : '아직 답변한 이의가 없습니다.',
                            )
                          : ListView.builder(
                              key: ValueKey(pending),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 16,
                              ),
                              itemCount: visible.length,
                              itemBuilder: (_, i) =>
                                  AppealCard(visible[i], manager: true),
                            ),
                    ),
                  ],
                );
              },
            ),
      ),
    );
  }
}
