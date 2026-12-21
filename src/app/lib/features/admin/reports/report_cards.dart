import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../settlements/settlement.dart';
import 'monthly_report.dart';
import 'sales_chart.dart';

class CenterSummary extends StatelessWidget {
  const CenterSummary(this.report, {super.key});
  final MonthlyReport report;
  @override
  Widget build(BuildContext context) {
    final r = report;
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SalesChart(r, key: ValueKey(r.month)),
        const SizedBox(height: 16),
        _CollectionCard(r),
        const SizedBox(height: 16),
        _RecoveryCard(r.recovery),
        const SizedBox(height: 16),
        Card(
          margin: EdgeInsets.zero,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  spacing: 6,
                  children: [
                    Text('정산 비용', style: theme.textTheme.titleMedium),
                    Text(r.state, style: theme.textTheme.labelLarge),
                  ],
                ),
                const SizedBox(height: 10),
                _Amount('판매 인센티브', r.incentive),
                _Amount('완료 수업료', r.teaching),
                _Amount('정산 비용 합계', r.cost, bold: true),
                const Divider(height: 20),
                _Amount('잔여 매출', r.balance, bold: true),
                _Amount('운영비', r.expenses.entered ? r.expenses.total : null),
                _Amount('예상 영업이익', r.profit.profit, bold: true),
                const SizedBox(height: 6),
                Text(
                  r.expenses.entered
                      ? '잔여 매출에서 입력한 운영비를 뺀 금액입니다.'
                      : '운영비·손익에서 기본급, 임대료 등을 입력해 주세요.',
                  style: theme.textTheme.bodySmall,
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 20),
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 6,
          children: [
            Text('회원 지표', style: theme.textTheme.titleMedium),
            Text('계약 보유 ${r.remaining}명'),
          ],
        ),
        const SizedBox(height: 8),
        Card(
          margin: EdgeInsets.zero,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final (i, m) in r.rates.indexed) ...[
                  if (i > 0) const Divider(height: 26),
                  Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    spacing: 8,
                    runSpacing: 4,
                    children: [
                      Text(m.label, style: theme.textTheme.titleSmall),
                      Text(
                        '${m.part}명 / ${m.base}명   ${m.display}',
                        style: theme.textTheme.titleSmall,
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  if (m.ratio != null)
                    LinearProgressIndicator(
                      value: m.ratio,
                      minHeight: 6,
                      borderRadius: BorderRadius.circular(6),
                      backgroundColor:
                          theme.colorScheme.surfaceContainerHighest,
                    ),
                  const SizedBox(height: 6),
                  Text(m.explanation, style: theme.textTheme.bodySmall),
                ],
              ],
            ),
          ),
        ),
        const SizedBox(height: 10),
        Text(
          '회원은 한 번씩만 셉니다. 선등록을 포함하고, 현재 계약 정보와 집계일까지의 수업 차감 이력으로 계산합니다.',
          style: theme.textTheme.bodySmall,
        ),
      ],
    );
  }
}

class _CollectionCard extends StatelessWidget {
  const _CollectionCard(this.report);
  final MonthlyReport report;

  @override
  Widget build(BuildContext context) {
    final r = report;
    final theme = Theme.of(context);
    final totals = r.collections;
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('계약 매출과 실제 수납', style: theme.textTheme.titleMedium),
            const SizedBox(height: 10),
            _Amount(r.trend.last.unknown > 0 ? '확인된 매출' : '계약 매출', r.sales),
            _Amount('결제액', totals.paid),
            _Amount('환불액', totals.refunded),
            _Amount('순수납액', totals.net, bold: true),
            _Amount('순수납 − 계약 매출', r.collectionDifference),
            const Divider(height: 20),
            for (final item in totals.methods.entries)
              _Amount(
                '${item.key.label} 순수납',
                item.value.paid - item.value.refunded,
              ),
            const SizedBox(height: 8),
            Text(
              '기록한 결제일과 환불일 기준입니다. 계약 등록 월과 달라 차액은 미수금과 다를 수 있습니다. 손익은 계약 매출 기준입니다.',
              style: theme.textTheme.bodySmall,
            ),
            TextButton(
              onPressed: () => context.push('/admin/payments'),
              child: const Text('회원별 수납 확인'),
            ),
          ],
        ),
      ),
    );
  }
}

class _RecoveryCard extends StatelessWidget {
  const _RecoveryCard(this.recovery);
  final MonthlyRecovery recovery;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final r = recovery;
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              spacing: 8,
              children: [
                Text('미수금 회수율', style: theme.textTheme.titleMedium),
                Text(r.label, style: theme.textTheme.titleMedium),
              ],
            ),
            const SizedBox(height: 12),
            if (r.ratio != null) ...[
              LinearProgressIndicator(
                value: r.ratio,
                backgroundColor: theme.colorScheme.surfaceContainerHighest,
                minHeight: 7,
                borderRadius: BorderRadius.circular(5),
              ),
              const SizedBox(height: 10),
            ],
            _Amount('월초 이월 미수금', r.opening),
            _Amount('신규 미수금', r.added),
            _Amount('회수 대상 ${r.contracts}건', r.target, bold: true),
            _Amount('미수금 회수액', r.recovered, bold: true),
            const SizedBox(height: 6),
            Text(
              '회수액을 이월·신규 미수금 합계로 나눕니다. 첫 결제 후 남은 금액만 신규로 잡고, 약속과 청구액 조정은 회수액에서 제외합니다.',
              style: theme.textTheme.bodySmall,
            ),
            TextButton(
              onPressed: () => context.push('/admin/receivables'),
              child: const Text('현재 미수금 회수 관리'),
            ),
          ],
        ),
      ),
    );
  }
}

class TrainerReportCard extends StatelessWidget {
  const TrainerReportCard(this.trainer, {super.key});
  final TrainerResult trainer;
  @override
  Widget build(BuildContext context) {
    final t = trainer;
    final theme = Theme.of(context);
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              spacing: 6,
              children: [
                Text(t.name, style: theme.textTheme.titleMedium),
                Text(
                  '${t.unknown > 0 ? '확인된 ' : ''}매출 ${won(t.sales)}',
                  style: theme.textTheme.titleMedium,
                ),
              ],
            ),
            Text('판매 ${t.contracts}건  ·  완료 수업 ${t.lessons}회'),
            if (t.issue != null)
              Text(t.issue!, style: TextStyle(color: theme.colorScheme.error)),
            const SizedBox(height: 10),
            _Amount('판매 인센티브', t.incentive),
            _Amount('수업료', t.teaching),
            _Amount('정산 비용 합계', t.cost, bold: true),
            const Divider(height: 16),
            _Amount('잔여 매출', t.balance, bold: true),
          ],
        ),
      ),
    );
  }
}

class _Amount extends StatelessWidget {
  const _Amount(this.title, this.value, {this.bold = false});
  final String title;
  final int? value;
  final bool bold;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 3),
    child: DefaultTextStyle.merge(
      style: TextStyle(fontWeight: bold ? FontWeight.w700 : FontWeight.w400),
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        spacing: 8,
        children: [Text(title), Text(value == null ? '계산 보류' : won(value!))],
      ),
    ),
  );
}
