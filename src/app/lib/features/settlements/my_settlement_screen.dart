import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/util/date_format_ko.dart';
import '../../core/widgets/async_state_views.dart';
import '../admin/settlements/settlement.dart';
import 'appeal_card.dart';
import 'appeal_dialog.dart';
import 'appeal_repository.dart';
import 'statement.dart';

class MySettlementScreen extends ConsumerWidget {
  const MySettlementScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final owner = ref.watch(statementOwnerProvider);
    // 이전 사용자가 선택한 달과 정산 내역을 다음 사용자에게 넘기지 않는다.
    return owner == null
        ? const Scaffold(body: AppLoadingView())
        : _History(key: ValueKey(owner));
  }
}

class _History extends ConsumerStatefulWidget {
  const _History({super.key});
  @override
  ConsumerState<_History> createState() => _HistoryState();
}

class _HistoryState extends ConsumerState<_History> {
  DateTime? selected;
  bool historyTab = false;

  @override
  Widget build(BuildContext context) {
    final provider = statementHistoryProvider(selected);
    final result = ref.watch(provider);
    void refresh() => ref.invalidate(provider);
    return Scaffold(
      appBar: AppBar(
        title: const Text('내 정산 내역'),
        actions: [
          IconButton(
            tooltip: '정산 새로고침',
            onPressed: refresh,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: SafeArea(
        child: result.when(
          skipLoadingOnRefresh: false,
          skipLoadingOnReload: false,
          loading: () => const AppLoadingView(),
          error: (_, _) =>
              AppErrorView(message: '정산 내역을 불러오지 못했습니다.', onRetry: refresh),
          data: (data) {
            if (data.months.isEmpty) {
              return const AppEmptyView(
                icon: Icons.receipt_long_outlined,
                title: '아직 확정된 정산이 없습니다.',
                message: '센터에서 월 정산을 확정하면 내 판매 인센티브와 수업료가 표시됩니다.',
              );
            }
            final month = data.month!;
            final statement = data.statement;
            final appeals = historyTab || statement == null;
            final canSubmit = statement != null && !data.awaitingReply;
            void submit([int? index]) {
              if (!canSubmit) return;
              final line = index == null ? null : statement.items[index];
              final subject = line == null
                  ? '월 전체 · 누락 및 기준 확인'
                  : '${line.title}\n${line.time}';
              writeAppeal(
                context,
                ref,
                id: statement.id,
                itemIndex: index,
                subject: '${monthLabel(month)} · $subject',
              );
            }

            final itemCount = appeals
                ? data.appeals.length
                : statement.items.length;
            return ListView.builder(
              key: ValueKey((month, appeals)),
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
              itemCount: 1 + itemCount,
              itemBuilder: (context, i) {
                if (i == 0) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Center(
                        child: DropdownButton<DateTime>(
                          value: data.months.contains(month) ? month : null,
                          hint: Text(monthLabel(month)),
                          underline: const SizedBox.shrink(),
                          style: Theme.of(context).textTheme.titleLarge,
                          items: [
                            for (final m in data.months)
                              DropdownMenuItem(
                                value: m,
                                child: Text(monthLabel(m)),
                              ),
                          ],
                          onChanged: (m) => setState(() {
                            selected = m;
                            historyTab = false;
                          }),
                        ),
                      ),
                      const SizedBox(height: 8),
                      if (statement != null) ...[
                        _StatementCard(statement),
                        const SizedBox(height: 12),
                        if (canSubmit)
                          OutlinedButton.icon(
                            icon: const Icon(Icons.rate_review_outlined),
                            label: const Text('월 정산 이의 제기'),
                            onPressed: () => submit(),
                          )
                        else
                          const Text('답변 대기 중입니다. 답변 후 다시 접수할 수 있습니다.'),
                        const SizedBox(height: 12),
                        SegmentedButton<bool>(
                          showSelectedIcon: false,
                          segments: [
                            const ButtonSegment(
                              value: false,
                              label: Text('건별 내역'),
                            ),
                            ButtonSegment(
                              value: true,
                              label: Text('이의 내역 ${data.appeals.length}'),
                            ),
                          ],
                          selected: {historyTab},
                          onSelectionChanged: (v) =>
                              setState(() => historyTab = v.single),
                        ),
                      ] else ...[
                        const Text('현재 이 달의 확정 내역이 없습니다.'),
                        if (data.appeals.isNotEmpty)
                          const Text('기존 이의와 센터 답변은 아래에서 확인할 수 있습니다.'),
                        TextButton(
                          onPressed: () => setState(() => selected = null),
                          child: const Text('최근 내역으로 이동'),
                        ),
                      ],
                      const SizedBox(height: 16),
                      if (statement != null && itemCount == 0)
                        Text(
                          appeals
                              ? '접수한 이의가 없습니다.'
                              : '판매 또는 완료 수업이 없습니다. 누락된 건은 월 정산 이의 제기로 알려 주세요.',
                        ),
                    ],
                  );
                }
                if (appeals) return AppealCard(data.appeals[i - 1]);
                final line = statement.items[i - 1];
                return Card(
                  margin: const EdgeInsets.only(bottom: 8),
                  child: ListTile(
                    title: Text(line.title),
                    subtitle: Text(
                      '${line.time}${line.adjusted ? ' · 정정됨' : ''}',
                    ),
                    trailing: canSubmit
                        ? TextButton(
                            onPressed: () => submit(i - 1),
                            child: const Text('이의 제기'),
                          )
                        : null,
                  ),
                );
              },
            );
          },
        ),
      ),
    );
  }
}

class _StatementCard extends StatelessWidget {
  const _StatementCard(this.data);
  final PersonalStatement data;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = theme.colorScheme.onInverseSurface;
    Widget detail(String title, String formula, int amount) => Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            spacing: 8,
            children: [
              Text(title),
              Text(
                won(amount),
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
            ],
          ),
          const SizedBox(height: 2),
          Text(
            formula,
            style: theme.textTheme.bodySmall?.copyWith(
              color: color.withValues(alpha: 0.8),
            ),
          ),
        ],
      ),
    );
    final d = data;
    return Card(
      color: theme.colorScheme.inverseSurface,
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: DefaultTextStyle(
          style: theme.textTheme.bodyMedium!.copyWith(color: color),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(Icons.lock_outline, size: 16, color: color),
                  const SizedBox(width: 6),
                  const Expanded(child: Text('내 확정 정산액')),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                won(d.total),
                style: theme.textTheme.headlineMedium?.copyWith(
                  fontWeight: FontWeight.bold,
                  color: color,
                ),
              ),
              Text(
                '${formatKoreanDateTime(d.closedAt)} 확정',
                style: theme.textTheme.bodySmall?.copyWith(color: color),
              ),
              const SizedBox(height: 8),
              Divider(color: color.withValues(alpha: 0.24), height: 14),
              detail(
                '판매 인센티브',
                d.bps == null
                    ? '판매 실적 없음'
                    : '판매 ${d.contracts}건 · ${won(d.sales)} × ${rateLabel(d.bps!)}%',
                d.incentive,
              ),
              detail(
                '수업료',
                d.fee == null
                    ? '완료 수업 없음'
                    : '완료 ${d.lessons}회 × ${won(d.fee!)}',
                d.teaching,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
