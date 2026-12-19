import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/util/date_format_ko.dart';
import '../../../core/widgets/async_state_views.dart';
import '../../operator/operator_page.dart';
import 'handover_dialog.dart';
import 'handover_providers.dart';
import 'handover_repository.dart';

class HandoverScreen extends ConsumerWidget {
  const HandoverScreen({super.key, this.trainerId});
  final String? trainerId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final overview = ref.watch(handoverOverviewProvider);
    return DefaultTabController(
      length: 2,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('회원 인수인계'),
          actions: [
            IconButton(
              onPressed: overview.isLoading
                  ? null
                  : () => ref.invalidate(handoverOverviewProvider),
              tooltip: '새로고침',
              icon: const Icon(Icons.refresh),
            ),
          ],
          bottom: const TabBar(
            tabs: [
              Tab(text: '담당 변경'),
              Tab(text: '변경 이력'),
            ],
          ),
        ),
        body: SafeArea(
          child: overview.when(
            loading: () => const AppLoadingView(),
            error: (_, _) => AppErrorView(
              message: '인수인계 정보를 불러오지 못했습니다. 센터 권한을 확인해 주세요.',
              onRetry: () => ref.invalidate(handoverOverviewProvider),
            ),
            data: (data) => TabBarView(
              children: [
                _MemberPicker(data: data, trainerId: trainerId),
                _History(items: data.history),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _MemberPicker extends ConsumerStatefulWidget {
  const _MemberPicker({required this.data, required this.trainerId});
  final String? trainerId;
  final HandoverOverview data;
  @override
  ConsumerState<_MemberPicker> createState() => _MemberPickerState();
}

class _MemberPickerState extends ConsumerState<_MemberPicker> {
  String _query = '';
  late String? _trainerId = widget.trainerId;

  Future<void> _open(
    HandoverMember member,
    List<HandoverTrainer> candidates,
  ) async {
    // 갱신 시 이 목록은 교체될 수 있으므로 성공 안내는 상위 화면의 메신저에 맡긴다.
    final messenger = ScaffoldMessenger.of(context);
    final repository = ref.read(handoverRepositoryProvider);
    final next = await operatorDialog<String>(
      context,
      ref,
      HandoverDialog(
        member: member,
        candidates: candidates,
        repository: repository,
      ),
      forCenter: true,
      barrierDismissible: false,
    );
    if (next != null && messenger.mounted) {
      messenger.showSnackBar(
        SnackBar(content: Text('${member.name} 회원의 담당자를 $next 트레이너로 변경했습니다.')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    if (widget.data.members.isEmpty) {
      return const AppEmptyView(
        icon: Icons.people_outline,
        message: '인수인계할 회원이 없습니다.',
      );
    }
    final assigned = widget.data.members.where(
      (m) => _trainerId == null || m.trainerId == _trainerId,
    );
    final results = assigned
        .where(
          (member) =>
              member.name.toLowerCase().contains(_query) ||
              member.trainer.toLowerCase().contains(_query),
        )
        .toList();
    final theme = Theme.of(context);
    final needsTrainer = assigned.any(
      (m) => !m.mixed && !widget.data.trainers.any((t) => t.id != m.trainerId),
    );
    return Column(
      children: [
        if (needsTrainer && MediaQuery.viewInsetsOf(context).bottom == 0)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
            child: Card(
              child: ListTile(
                title: const Text('같은 센터에 활동 중인 다른 트레이너가 없습니다.'),
                subtitle: const Text('트레이너 관리에서 초대하거나 활동을 재개해 주세요.'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () async {
                  await context.push('/admin/trainers');
                  if (mounted) ref.invalidate(handoverOverviewProvider);
                },
              ),
            ),
          ),
        if (_trainerId != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    assigned.isEmpty
                        ? '담당 회원 없음'
                        : '${assigned.first.trainer} 담당 · ${assigned.length}명',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
                TextButton(
                  onPressed: () => setState(() => _trainerId = null),
                  child: const Text('전체 회원 보기'),
                ),
              ],
            ),
          ),
        Padding(
          padding: const EdgeInsets.all(16),
          child: TextField(
            decoration: const InputDecoration(
              prefixIcon: Icon(Icons.search),
              hintText: '회원명, 연락처 끝자리, 담당자',
            ),
            onChanged: (value) =>
                setState(() => _query = value.trim().toLowerCase()),
          ),
        ),
        Expanded(
          child: results.isEmpty
              ? AppEmptyView(
                  icon: Icons.search_off,
                  message: assigned.isEmpty
                      ? '이 트레이너에게 남은 회원이 없습니다.'
                      : '검색 결과가 없습니다.',
                )
              : ListView.separated(
                  keyboardDismissBehavior:
                      ScrollViewKeyboardDismissBehavior.onDrag,
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  itemCount: results.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 10),
                  itemBuilder: (context, i) {
                    final member = results[i];
                    final candidates = widget.data.trainers
                        .where((t) => t.id != member.trainerId)
                        .toList();
                    final reason = member.mixed
                        ? '계약별 담당자 또는 소속이 달라 일괄 인계할 수 없습니다.'
                        : candidates.isEmpty
                        ? '인계할 트레이너가 필요합니다.'
                        : null;
                    return Card(
                      clipBehavior: Clip.antiAlias,
                      child: ListTile(
                        contentPadding: const EdgeInsets.symmetric(
                          vertical: 8,
                          horizontal: 16,
                        ),
                        title: Text(
                          member.name,
                          style: theme.textTheme.titleMedium,
                        ),
                        subtitle: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const SizedBox(height: 4),
                            Text(
                              '현재 담당  ${member.trainer}',
                              style: theme.textTheme.bodyMedium,
                            ),
                            const SizedBox(height: 6),
                            Text(
                              member.summary,
                              style: theme.textTheme.bodyMedium,
                            ),
                            if (reason != null)
                              Text(
                                reason,
                                style: Theme.of(context).textTheme.bodySmall,
                              ),
                          ],
                        ),
                        trailing: reason == null
                            ? const Icon(Icons.chevron_right)
                            : null,
                        onTap: reason == null
                            ? () => _open(member, candidates)
                            : null,
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }
}

class _History extends StatelessWidget {
  const _History({required this.items});
  final List<HandoverHistory> items;

  @override
  Widget build(BuildContext context) {
    if (items.isEmpty) {
      return const AppEmptyView(
        icon: Icons.history,
        message: '아직 담당 변경 이력이 없습니다.',
      );
    }
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const Text('최근 50건 · 변경 당시 기준'),
        for (final item in items)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      item.member,
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    const SizedBox(height: 6),
                    Text(
                      '${item.previous} → ${item.next}',
                      style: Theme.of(context).textTheme.titleSmall,
                    ),
                    const SizedBox(height: 8),
                    Text(
                      '계약 ${item.contracts}건 · 잔여 ${item.remaining}회 · 예약 ${item.bookings}건',
                    ),
                    const Divider(height: 24),
                    Text('처리자 ${item.actor}'),
                    Text(
                      formatKoreanDateTime(item.date),
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }
}
