/// 운영자 문의함 화면 — 사용자 문의 확인·처리 (`/admin/support`).
///
/// 전용 운영자는 로그인 직후, 센터 관리자는 대시보드를 거쳐 진입한다. 미처리(open) 문의가 위에, 처리완료는 아래에.
/// '처리완료' 버튼으로 상태를 바꾼다(본문은 수정하지 않음).
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/util/date_format_ko.dart';
import '../../../core/widgets/async_state_views.dart';
import 'deletion_reasons_screen.dart';
import 'support_inbox_providers.dart';
import 'support_inbox_repository.dart';

class SupportInboxScreen extends ConsumerWidget {
  const SupportInboxScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(supportInquiriesProvider);
    final operator = ref.watch(serviceOperatorProvider);
    ref.listen(markInquiryHandledControllerProvider, (_, state) {
      if (!state.hasError) return;
      // 다른 담당자가 먼저 처리한 경우에도 성공한 것으로 오인하지 않게 목록을 갱신한다.
      ref.invalidate(supportInquiriesProvider);
      ref.invalidate(openInquiryCountProvider);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('처리 상태를 저장하지 못했습니다. 목록을 다시 확인해 주세요.')),
      );
    });

    return Scaffold(
      appBar: AppBar(
        title: Text(operator ? '전체 문의함' : '문의함'),
        actions: [
          IconButton(
            tooltip: '새로고침',
            icon: const Icon(Icons.refresh),
            onPressed: () {
              ref.invalidate(supportInquiriesProvider);
              ref.invalidate(openInquiryCountProvider);
            },
          ),
          if (operator) ...[
            IconButton(
              tooltip: '탈퇴 사유',
              icon: const Icon(Icons.person_remove_outlined),
              onPressed: () => Navigator.of(context).push<void>(
                MaterialPageRoute(
                  builder: (_) => const DeletionReasonsScreen(),
                ),
              ),
            ),
            IconButton(
              tooltip: '설정',
              icon: const Icon(Icons.settings_outlined),
              onPressed: () => context.push('/settings'),
            ),
          ],
        ],
      ),
      body: async.when(
        loading: () => const AppLoadingView(),
        error: (e, _) => AppErrorView(
          message: '문의를 불러오지 못했습니다.\n잠시 후 다시 시도해 주세요.',
          onRetry: () => ref.invalidate(supportInquiriesProvider),
        ),
        data: (items) {
          if (items.isEmpty) {
            return const AppEmptyView(
              icon: Icons.inbox_outlined,
              message: '들어온 문의가 없습니다.',
            );
          }
          return RefreshIndicator(
            onRefresh: () async => ref.invalidate(supportInquiriesProvider),
            child: ListView.separated(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
              itemCount: items.length,
              separatorBuilder: (_, _) => const SizedBox(height: 12),
              itemBuilder: (context, i) =>
                  _InquiryCard(item: items[i], operator: operator),
            ),
          );
        },
      ),
    );
  }
}

class _InquiryCard extends ConsumerWidget {
  const _InquiryCard({required this.item, required this.operator});
  final bool operator;
  final SupportInquiry item;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final busy = ref.watch(markInquiryHandledControllerProvider).isLoading;

    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: 8,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                _StatusChip(isOpen: item.isOpen),
                if (operator)
                  Text(
                    item.centerId == null ? '센터 미확인' : '센터 접수',
                    style: theme.textTheme.bodySmall,
                  ),
                if (item.role != null)
                  Text(
                    _roleLabel(item.role!),
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                if (item.createdAt != null)
                  Text(
                    formatKoreanDateTime(item.createdAt!),
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 10),
            Text(item.message, style: theme.textTheme.bodyMedium),
            const SizedBox(height: 8),
            Row(
              children: [
                if (item.appVersion != null)
                  Flexible(
                    child: Text(
                      'v${item.appVersion}',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ),
                const Spacer(),
                if (item.isOpen)
                  TextButton.icon(
                    onPressed: busy
                        ? null
                        : () => ref
                              .read(
                                markInquiryHandledControllerProvider.notifier,
                              )
                              .markHandled(item.id),
                    icon: const Icon(Icons.check, size: 18),
                    label: const Text('처리완료'),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  static String _roleLabel(String role) {
    switch (role) {
      case 'trainer':
        return '트레이너';
      case 'member':
        return '회원';
      case 'admin':
        return '관리자';
      default:
        return role;
    }
  }
}

class _StatusChip extends StatelessWidget {
  const _StatusChip({required this.isOpen});
  final bool isOpen;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final bg = isOpen ? colors.errorContainer : colors.surfaceContainerHighest;
    final fg = isOpen ? colors.onErrorContainer : colors.onSurfaceVariant;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Text(
        isOpen ? '미처리' : '처리완료',
        style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: fg),
      ),
    );
  }
}
