import 'package:flutter/material.dart';

import '../../../core/theme/app_theme.dart';
import '../settlements/settlement.dart';
import 'expense_dialogs.dart';
import 'monthly_report.dart';
import 'operating_expense.dart';

class ProfitOverview extends StatelessWidget {
  const ProfitOverview(this.report, {super.key, required this.open});
  final MonthlyReport report;
  final ValueChanged<Widget> open;

  @override
  Widget build(BuildContext context) {
    final r = report;
    final book = r.expenses;
    final p = r.profit;
    final theme = Theme.of(context);
    final target = p.breakEven;
    final gap = target == null ? null : r.sales - target;
    Widget line(String label, int? value) => Padding(
      padding: const EdgeInsets.only(top: 7),
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        spacing: 8,
        children: [Text(label), Text(value == null ? '—' : won(value))],
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Card(
          color: AppTheme.ink,
          margin: EdgeInsets.zero,
          child: Padding(
            padding: const EdgeInsets.all(18),
            child: DefaultTextStyle(
              style: theme.textTheme.bodyMedium!.copyWith(color: Colors.white),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    spacing: 8,
                    children: [
                      const Text('예상 영업이익'),
                      Text(
                        '${r.state} · ${book.state}',
                        style: const TextStyle(color: Colors.white70),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    p.profit == null ? '계산 보류' : won(p.profit!),
                    style: theme.textTheme.headlineMedium?.copyWith(
                      color: Colors.white,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  if (p.margin != null) Text('영업이익률 ${percent(p.margin!)}'),
                  if (p.blocked != null) Text(p.blocked!),
                  const Divider(height: 22, color: Colors.white24),
                  line(r.trend.last.unknown == 0 ? '계약 매출' : '확인된 매출', r.sales),
                  line('정산 비용', r.cost),
                  line('운영비', book.entered ? book.total : null),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(height: 12),
        FilledButton.icon(
          onPressed: () => open(ExpenseForm(month: r.month, book: book)),
          icon: const Icon(Icons.add),
          label: const Text('운영비 추가'),
        ),
        if (book.copyable.isNotEmpty)
          OutlinedButton.icon(
            onPressed: () => open(
              ExpenseConfirmation(
                month: r.month,
                action: ExpenseAction.copy,
                copyable: book.copyable,
              ),
            ),
            icon: const Icon(Icons.content_copy_outlined),
            label: Text('전월 고정비 가져오기 ${book.copyable.length}건'),
          ),
        if (book.entries.isEmpty)
          TextButton(
            onPressed: () => open(
              ExpenseConfirmation(
                month: r.month,
                action: book.confirmedZero
                    ? ExpenseAction.reset
                    : ExpenseAction.zero,
              ),
            ),
            child: Text(book.confirmedZero ? '0원 확인 취소' : '이번 달 운영비 0원 확인'),
          ),
        const SizedBox(height: 12),
        Card(
          margin: EdgeInsets.zero,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text('손익분기 매출', style: theme.textTheme.titleSmall),
                const SizedBox(height: 4),
                Text(
                  target == null ? '산출 불가' : won(target),
                  style: theme.textTheme.headlineSmall?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                ),
                if (gap != null)
                  Text(
                    gap == 0
                        ? '손익분기점 도달'
                        : gap > 0
                        ? '현재 매출이 ${won(gap)} 높습니다.'
                        : '매출 ${won(-gap)}이 더 필요합니다.',
                  )
                else
                  Text(p.breakEvenNote!),
                const Divider(height: 20),
                line('고정비 · 기본급 포함', p.fixed),
                line('변동비 · 정산 비용 포함', p.variable),
                const SizedBox(height: 10),
                Text(
                  '이달의 매출 대비 변동비 비율이 유지된다고 가정한 추정치입니다. 장비 구매는 입력한 달에 전액 반영됩니다.',
                  style: theme.textTheme.bodySmall,
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 18),
        Text(
          '운영비 내역 ${book.entries.length}건',
          style: theme.textTheme.titleMedium,
        ),
        const SizedBox(height: 6),
        Text(
          book.entered
              ? '고정비 ${won(book.fixed)}  ·  변동비 ${won(book.variable)}'
              : '기본급, 임대료, 관리비, 마케팅비 등을 등록하세요.',
        ),
        const SizedBox(height: 10),
      ],
    );
  }
}

class ExpenseTile extends StatelessWidget {
  const ExpenseTile(this.report, this.entry, {super.key, required this.open});
  final MonthlyReport report;
  final ExpenseEntry entry;
  final ValueChanged<Widget> open;

  @override
  Widget build(BuildContext context) {
    final e = entry;
    void edit() =>
        open(ExpenseForm(month: report.month, book: report.expenses, entry: e));
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 10, 6, 10),
        child: Row(
          children: [
            Expanded(
              child: InkWell(
                onTap: edit,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${e.kind} · ${e.category.label}${e.copied ? ' · 전월 복사' : ''}',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                    const SizedBox(height: 6),
                    Text(e.title),
                    Text(
                      won(e.amount),
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                  ],
                ),
              ),
            ),
            IconButton(
              tooltip: '${e.title} 수정',
              icon: const Icon(Icons.edit_outlined),
              onPressed: edit,
            ),
            IconButton(
              tooltip: '${e.title} 삭제',
              icon: const Icon(Icons.delete_outline),
              onPressed: () => open(
                ExpenseConfirmation(
                  month: report.month,
                  action: ExpenseAction.delete,
                  entry: e,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
