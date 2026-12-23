import 'package:flutter/material.dart';

import '../../../core/util/date_format_ko.dart';
import 'settlement.dart';

class SettlementSummary extends StatelessWidget {
  const SettlementSummary({super.key, required this.report});
  final Settlement report;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final partial = report.missing > 0 || report.needRates > 0;
    return Card(
      color: colors.inverseSurface,
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: DefaultTextStyle(
          style: theme.textTheme.bodyMedium!.copyWith(
            color: colors.onInverseSurface,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      partial
                          ? '계산된 정산액'
                          : report.closed
                          ? '확정 정산액'
                          : '예상 정산액',
                    ),
                  ),
                  Icon(
                    report.closed
                        ? Icons.lock_outline
                        : Icons.edit_calendar_outlined,
                    size: 16,
                    color: colors.onInverseSurface,
                  ),
                  const SizedBox(width: 5),
                  Text(report.closed ? '확정' : '검토 중'),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                won(report.total),
                style: theme.textTheme.headlineMedium?.copyWith(
                  color: colors.onInverseSurface,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 16),
              Wrap(
                spacing: 18,
                runSpacing: 6,
                children: [
                  Text('판매액  ${won(report.sales)}'),
                  Text('완료 수업  ${report.lessons}회'),
                ],
              ),
              if (report.closedAt case final date?) ...[
                const SizedBox(height: 8),
                Text('${formatKoreanDateTime(date)} 확정'),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class EarningsCard extends StatelessWidget {
  const EarningsCard({super.key, required this.trainer, required this.onEdit});
  final TrainerEarnings trainer;
  final VoidCallback? onEdit;

  @override
  Widget build(BuildContext context) {
    final t = trainer;
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Card(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                spacing: 12,
                runSpacing: 4,
                children: [
                  Text(
                    t.name + (t.inactive ? ' · 활동 중지' : ''),
                    style: theme.textTheme.titleMedium,
                  ),
                  Text(
                    t.total == null
                        ? (t.hasActivity ? '기준 미설정' : '실적 없음')
                        : won(t.total!),
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                '판매 ${t.contracts}건 · ${won(t.sales)}   /   완료 ${t.lessons}회',
              ),
              if (t.bps != null) ...[
                const Divider(height: 22),
                _Amount('인센티브  ${rateLabel(t.bps!)}%', value: t.incentive!),
                const SizedBox(height: 6),
                _Amount(
                  '수업료  ${t.lessons}회 × ${won(t.fee!)}',
                  value: t.teaching!,
                ),
              ],
              if (onEdit != null)
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        t.starts == null ? '' : '${monthLabel(t.starts!)}부터 적용',
                        style: theme.textTheme.bodySmall,
                      ),
                    ),
                    TextButton(
                      onPressed: onEdit,
                      child: Text(t.bps == null ? '기준 설정' : '기준 변경'),
                    ),
                  ],
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Amount extends StatelessWidget {
  const _Amount(this.label, {required this.value});
  final String label;
  final int value;
  @override
  Widget build(BuildContext context) => Wrap(
    alignment: WrapAlignment.spaceBetween,
    spacing: 12,
    runSpacing: 4,
    children: [
      Text(label),
      Text(won(value), style: Theme.of(context).textTheme.titleSmall),
    ],
  );
}

class SettlementLine extends StatelessWidget {
  const SettlementLine({
    super.key,
    required this.report,
    required this.item,
    required this.onEdit,
  });
  final Settlement report;
  final SettlementItem item;
  final VoidCallback? onEdit;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final label = item.sale
        ? (item.price == null ? '판매액 미입력' : '판매 ${won(item.price!)}')
        : '완료 수업';
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Card(
        child: ListTile(
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 16,
            vertical: 8,
          ),
          title: Text('${item.member} · $label'),
          subtitle: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const SizedBox(height: 6),
              Text(
                '${item.role}  ${report.trainerNames[item.trainerId] ?? "미지정"}',
                style: theme.textTheme.bodyMedium,
              ),
              const SizedBox(height: 4),
              Text(
                '${formatKoreanDate(item.date)} ${formatHm(item.date)}${item.adjusted ? " · 정정됨" : ""}',
              ),
            ],
          ),
          trailing: onEdit == null
              ? null
              : Icon(
                  item.missing ? Icons.error_outline : Icons.edit_outlined,
                  color: item.missing ? theme.colorScheme.error : null,
                ),
          onTap: onEdit,
        ),
      ),
    );
  }
}
