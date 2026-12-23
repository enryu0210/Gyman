import 'package:flutter/material.dart';

import '../../../core/util/date_format_ko.dart';
import '../settlements/settlement.dart';
import 'contact_panel.dart';
import 'member_payment.dart';
import 'payment_form.dart';

class MemberHeader extends StatelessWidget {
  const MemberHeader(this.member, {super.key});
  final MemberPayments member;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            '${member.name}  ·  계약 ${member.contracts.length}건',
            style: theme.textTheme.titleLarge,
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 16,
            children: [
              Text('순수납 ${won(member.net)}'),
              Text(
                '미수 ${won(member.outstanding)}',
                style: theme.textTheme.titleSmall,
              ),
            ],
          ),
          if (member.unknown > 0)
            Text('수납 미확인 ${member.unknown}건은 합계에서 제외했습니다.'),
          const SizedBox(height: 5),
          Text(
            '실제 입출금만 기록하세요. 결제 승인이나 송금은 별도로 진행해 주세요.',
            style: theme.textTheme.bodySmall,
          ),
        ],
      ),
    );
  }
}

class ContractCard extends StatelessWidget {
  const ContractCard(
    this.contract,
    this.today, {
    super.key,
    required this.open,
  });
  final PaymentContract contract;
  final DateTime today;
  final ValueChanged<Widget> open;

  @override
  Widget build(BuildContext context) {
    final c = contract;
    final theme = Theme.of(context);
    void edit(PaymentAction action, [PaymentEntry? entry]) => open(
      PaymentForm(contract: c, today: today, action: action, entry: entry),
    );
    Widget line(String label, int? value, {bool bold = false}) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: DefaultTextStyle.merge(
        style: TextStyle(
          fontWeight: bold ? FontWeight.bold : FontWeight.normal,
        ),
        child: Wrap(
          alignment: WrapAlignment.spaceBetween,
          spacing: 8,
          children: [Text(label), Text(value == null ? '미입력' : won(value))],
        ),
      ),
    );

    return Card(
      margin: const EdgeInsets.only(bottom: 16),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              spacing: 6,
              children: [
                Text(
                  c.archived ? '보관 계약' : 'PT ${c.sessions}회',
                  style: theme.textTheme.titleMedium,
                ),
                Text(
                  c.state(today),
                  style: theme.textTheme.titleSmall?.copyWith(
                    color: !c.archived && (c.due?.isBefore(today) ?? false)
                        ? theme.colorScheme.error
                        : null,
                  ),
                ),
              ],
            ),
            Text(
              '${c.start == null ? '' : "${formatKoreanDate(c.start!)} 시작  ·  "}#${c.shortId}',
              style: theme.textTheme.bodySmall,
            ),
            const Divider(height: 22),
            if (!c.archived) line('원계약 금액', c.price),
            if (c.unknown)
              Text(
                c.price == null
                    ? '청구 기준액을 먼저 입력해 주세요.'
                    : '첫 결제를 기록하거나 청구 기준액과 예정일을 확인해 주세요.',
                style: theme.textTheme.bodySmall,
              )
            else ...[
              if (c.base != c.price && !c.archived) line('수납용 기준액', c.base),
              if (c.refunded > 0 || c.closed) line('환불 후 청구액', c.billed),
              line('누적 결제', c.paid),
              line('누적 환불', c.refunded),
              line('순수납', c.net, bold: true),
              if (!c.archived) line('남은 미수금', c.outstanding, bold: true),
              if (!c.archived && c.due != null)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text('다음 결제일  ${formatKoreanDate(c.due!)}'),
                ),
            ],
            if (!c.archived && !c.closed) ...[
              const SizedBox(height: 12),
              if ((c.payable ?? 0) > 0)
                FilledButton.icon(
                  icon: const Icon(Icons.add),
                  label: const Text('결제 기록'),
                  onPressed: () => edit(PaymentAction.pay),
                ),
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                children: [
                  TextButton(
                    onPressed: () => edit(PaymentAction.plan),
                    child: const Text('청구액·예정일'),
                  ),
                  if (c.net > 0)
                    TextButton(
                      onPressed: () => edit(PaymentAction.full),
                      child: const Text('계약 전체 환불'),
                    ),
                ],
              ),
            ],
            ContactPanel(c, today, open: open),
            if (c.entries.isNotEmpty) ...[
              const Divider(height: 20),
              Text('거래 내역', style: theme.textTheme.titleSmall),
              for (final e in c.entries)
                _EntryRow(contract: c, entry: e, edit: edit),
            ],
          ],
        ),
      ),
    );
  }
}

class _EntryRow extends StatelessWidget {
  const _EntryRow({
    required this.contract,
    required this.entry,
    required this.edit,
  });
  final PaymentContract contract;
  final PaymentEntry entry;
  final void Function(PaymentAction, PaymentEntry) edit;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final e = entry;
    final available = contract.available(e);
    final canRefund = !contract.archived && !contract.closed && available > 0;
    final canVoid = contract.canVoid(e);
    final method = e.method.label;
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            spacing: 8,
            children: [
              Text('$method ${e.label}${e.voided ? ' · 기록 취소' : ''}'),
              Text(
                '${e.payment ? '+' : '−'}${won(e.amount)}',
                style: theme.textTheme.titleSmall?.copyWith(
                  decoration: e.voided ? TextDecoration.lineThrough : null,
                ),
              ),
            ],
          ),
          const SizedBox(height: 3),
          Text(
            '${formatKoreanDate(e.date)}${canRefund ? '  ·  환불 가능 ${won(available)}' : ''}',
            style: theme.textTheme.bodySmall,
          ),
          if (canRefund || canVoid)
            Wrap(
              alignment: WrapAlignment.end,
              children: [
                if (canVoid)
                  TextButton(
                    onPressed: () => edit(PaymentAction.voidEntry, e),
                    child: const Text('기록 취소'),
                  ),
                if (canRefund)
                  TextButton(
                    onPressed: () => edit(PaymentAction.refund, e),
                    child: const Text('건별 환불'),
                  ),
              ],
            ),
        ],
      ),
    );
  }
}
