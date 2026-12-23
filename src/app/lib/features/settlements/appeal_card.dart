import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/util/date_format_ko.dart';
import '../admin/settlements/settlement.dart';
import 'appeal_dialog.dart';
import 'appeal_repository.dart';
import 'statement.dart';

class AppealCard extends ConsumerWidget {
  const AppealCard(this.appeal, {super.key, this.manager = false});
  final SettlementAppeal appeal;
  final bool manager;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final a = appeal;
    final theme = Theme.of(context);
    final item = a.item;
    final subject = item == null ? '월 전체' : item.title;
    final label = '${a.trainer} · ${monthLabel(a.month)}';
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 8,
              runSpacing: 6,
              children: [
                Text(
                  manager ? label : subject,
                  style: theme.textTheme.titleMedium,
                ),
                DecoratedBox(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(20),
                    color: a.pending
                        ? theme.colorScheme.primaryContainer
                        : theme.colorScheme.surfaceContainerHighest,
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 4,
                    ),
                    child: Text(
                      a.pending ? '답변 대기' : '답변 완료',
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: a.pending
                            ? theme.colorScheme.onPrimaryContainer
                            : theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                ),
              ],
            ),
            if (manager || item != null)
              Text(
                [if (manager) subject, if (item != null) item.time].join(' · '),
              ),
            if (a.withdrawn)
              Text(
                '이전 확정본 · ${formatKoreanDateTime(a.closedAt)} 확정 후 취소',
                style: theme.textTheme.bodySmall,
              ),
            const SizedBox(height: 12),
            Text(a.reason),
            const SizedBox(height: 4),
            Text(
              '${formatKoreanDateTime(a.createdAt)} 접수',
              style: theme.textTheme.bodySmall,
            ),
            if (a.answer != null) ...[
              const Divider(height: 24),
              Text('센터 답변', style: theme.textTheme.labelLarge),
              const SizedBox(height: 6),
              Text(a.answer!),
              const SizedBox(height: 4),
              Text(
                formatKoreanDateTime(a.answeredAt!),
                style: theme.textTheme.bodySmall,
              ),
            ],
            if (manager) ...[
              const SizedBox(height: 10),
              Wrap(
                alignment: WrapAlignment.end,
                spacing: 8,
                children: [
                  TextButton(
                    onPressed: () async {
                      await context.push<void>(
                        '/admin/settlements',
                        extra: a.month,
                      );
                      // 관리자가 확정을 취소했다면 기존 접수 건에 이전 확정본임을 표시한다.
                      if (context.mounted) ref.invalidate(appealInboxProvider);
                    },
                    child: const Text('해당 월 정산 보기'),
                  ),
                  if (a.pending)
                    FilledButton.tonal(
                      onPressed: () => writeAppeal(
                        context,
                        ref,
                        subject:
                            '$label\n$subject${item == null ? '' : ' · ${item.time}'}\n${a.reason}',
                        id: a.id,
                        reply: true,
                      ),
                      child: const Text('답변 작성'),
                    ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}
