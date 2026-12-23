import 'package:flutter/material.dart';

import '../../../core/util/date_format_ko.dart';
import '../settlements/settlement.dart';
import 'member_payment.dart';

class PaymentForm extends StatefulWidget {
  const PaymentForm({
    super.key,
    required this.contract,
    required this.today,
    required this.action,
    this.entry,
  });
  final PaymentContract contract;
  final DateTime today;
  final PaymentAction action;
  final PaymentEntry? entry;

  @override
  State<PaymentForm> createState() => _PaymentFormState();
}

class _PaymentFormState extends State<PaymentForm> {
  final form = GlobalKey<FormState>();
  PaymentContract get contract => widget.contract;
  PaymentAction get action => widget.action;
  PaymentEntry get entry => widget.entry!;
  bool get plan => action == PaymentAction.plan;
  bool get pay => action == PaymentAction.pay;
  bool get refund => action == PaymentAction.refund;
  bool get full => action == PaymentAction.full;
  int get limit => pay ? contract.payable! : contract.available(entry);
  late final initialBase = contract.base ?? contract.price;
  late final amount = TextEditingController(
    text: plan && initialBase != null
        ? won(initialBase!).replaceAll('원', '')
        : null,
  );
  late DateTime date = widget.today;
  late DateTime? due = contract.due;
  PayMethod method = PayMethod.card;

  @override
  void dispose() {
    amount.dispose();
    super.dispose();
  }

  Future<void> _chooseDate(bool isDue) async {
    // 다음 예정일을 등록하더라도 실제 수납과 환불에는 미래 날짜를 쓰지 않는다.
    final first = refund
        ? entry.date
        : full
        ? contract.entries
              .where((e) => !e.voided)
              .map((e) => e.date)
              .reduce((a, b) => a.isAfter(b) ? a : b)
        : DateTime(1);
    final result = await showDatePicker(
      context: context,
      currentDate: widget.today,
      confirmText: '선택',
      cancelText: '닫기',
      initialDate: isDue ? due ?? widget.today : date,
      firstDate: first,
      lastDate: isDue ? DateTime(9999, 12, 31) : widget.today,
      helpText: isDue
          ? '다음 결제 예정일'
          : pay
          ? '결제일'
          : '환불일',
    );
    if (!mounted || result == null) return;
    setState(() {
      if (isDue) {
        due = result;
      } else {
        date = result;
      }
    });
  }

  String? _validate(String? input) {
    final value = parseWon(input ?? '');
    if (value == null || (!plan && value == 0)) {
      return plan ? '0원 이상으로 입력해 주세요.' : '1원 이상으로 입력해 주세요.';
    }
    if (plan && value < contract.paid) return '누적 결제액보다 작습니다.';
    if (!plan && value > limit) {
      return pay ? '미수 잔액을 초과했습니다.' : '환불 가능액을 초과했습니다.';
    }
    return null;
  }

  int? get remaining {
    final value = parseWon(amount.text);
    if (plan) return value == null ? null : value - contract.paid;
    if (pay) return limit - (value ?? 0);
    return null;
  }

  void _submit() {
    if (!form.currentState!.validate()) return;
    Navigator.pop(
      context,
      PaymentChange(
        action,
        amount: plan || pay || refund ? parseWon(amount.text) : null,
        method: pay ? method : null,
        date: pay || refund || full ? date : null,
        due: (remaining ?? 0) > 0 ? due : null,
        entryId: widget.entry?.id,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final title = switch (action) {
      PaymentAction.plan => '청구액·예정일',
      PaymentAction.pay => '결제 기록',
      PaymentAction.refund => '건별 환불',
      PaymentAction.full => '계약 전체 환불',
      PaymentAction.voidEntry => '기록 취소',
    };
    final c = contract;
    final hint = switch (action) {
      PaymentAction.plan =>
        '환불 전 기준액입니다. 원계약과 정산은 유지되며, 미수금은 기준액에서 누적 결제액을 뺀 금액입니다.',
      PaymentAction.pay => '이미 받은 금액만 입력하세요. 분할 결제는 수단별로 나눠 기록합니다.',
      PaymentAction.refund =>
        '청구액도 함께 줄어 기존 미수금은 유지됩니다. 남은 청구까지 끝내려면 계약 전체 환불을 선택하세요.',
      PaymentAction.full =>
        '남은 순수납 ${won(c.net)}을 전부 환불한 것으로 기록하고 미수금 ${won(c.outstanding)} 청구를 종료합니다. 수업과 정산은 유지됩니다.',
      PaymentAction.voidEntry =>
        entry.kind == PaymentAction.full
            ? '같은 전체 환불의 모든 기록을 취소하고 청구를 다시 시작합니다. 예정일은 다시 지정해 주세요.'
            : '오입력한 거래를 원래 거래 월의 합계에서 제외합니다. 취소 이력은 남습니다.',
    };
    return AlertDialog(
      scrollable: true,
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
      title: Text(title),
      content: Form(
        key: form,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              '${c.name}  ·  PT ${c.sessions}회  #${c.shortId}',
              style: theme.textTheme.titleSmall,
            ),
            const SizedBox(height: 8),
            if (widget.entry != null)
              Text(
                '${formatKoreanDate(entry.date)}  ·  ${entry.method.label} ${entry.label} ${won(entry.amount)}',
              ),
            Text(hint, style: theme.textTheme.bodySmall),
            const SizedBox(height: 14),
            if (pay) ...[
              SegmentedButton<PayMethod>(
                showSelectedIcon: false,
                segments: [
                  for (final m in PayMethod.values)
                    ButtonSegment(value: m, label: Text(m.label)),
                ],
                selected: {method},
                onSelectionChanged: (s) => setState(() => method = s.single),
              ),
              const SizedBox(height: 12),
            ],
            if (plan || pay || refund) ...[
              TextFormField(
                controller: amount,
                keyboardType: TextInputType.number,
                validator: _validate,
                onChanged: (_) => setState(() {}),
                decoration: InputDecoration(
                  labelText: plan
                      ? '청구 기준액'
                      : pay
                      ? '결제 금액'
                      : '환불 금액',
                  suffixText: '원',
                ),
              ),
              if (plan)
                Text('누적 결제 ${won(c.paid)}', style: theme.textTheme.bodySmall)
              else
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton(
                    onPressed: () =>
                        setState(() => amount.text = limit.toString()),
                    child: Text('${pay ? '잔액' : '환불 가능액'} ${won(limit)} 입력'),
                  ),
                ),
            ],
            if (full)
              for (final e in c.entries.where((e) => c.available(e) > 0))
                Text(
                  '${formatKoreanDate(e.date)}  ·  ${e.method.label}  ${won(c.available(e))}',
                ),
            if (pay || refund || full)
              OutlinedButton.icon(
                icon: const Icon(Icons.calendar_today_outlined, size: 17),
                onPressed: () => _chooseDate(false),
                label: Text(
                  '${pay ? '결제일' : '환불일'}  ${formatKoreanDate(date)}',
                ),
              ),
            if (remaining != null && remaining! >= 0) ...[
              const SizedBox(height: 8),
              Text(
                '저장 후 미수금  ${won(remaining!)}',
                style: theme.textTheme.titleSmall,
              ),
              if (remaining! > 0)
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        onPressed: () => _chooseDate(true),
                        child: Text(
                          '예정일  ${due == null ? '선택' : formatKoreanDate(due!)}',
                        ),
                      ),
                    ),
                    if (due != null)
                      IconButton(
                        tooltip: '예정일 지우기',
                        onPressed: () => setState(() => due = null),
                        icon: const Icon(Icons.close),
                      ),
                  ],
                ),
            ],
            if (!plan)
              Text('실제 승인·송금은 진행되지 않습니다.', style: theme.textTheme.bodySmall),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('닫기'),
        ),
        FilledButton(
          onPressed: _submit,
          child: Text(switch (action) {
            PaymentAction.plan => '청구 확인',
            PaymentAction.pay => '결제 저장',
            PaymentAction.refund => '환불 기록',
            PaymentAction.full => '전체 환불 기록',
            PaymentAction.voidEntry => '기록 취소 확인',
          }),
        ),
      ],
    );
  }
}
