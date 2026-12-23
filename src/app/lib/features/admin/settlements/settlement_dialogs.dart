import 'package:flutter/material.dart';

import '../../../core/util/date_format_ko.dart';
import 'settlement.dart';

class RatesDialog extends StatefulWidget {
  const RatesDialog({super.key, required this.month, required this.trainer});
  final DateTime month;
  final TrainerEarnings trainer;
  @override
  State<RatesDialog> createState() => _RatesDialogState();
}

class _RatesDialogState extends State<RatesDialog> {
  late int? bps = widget.trainer.bps;
  late int? fee = widget.trainer.fee;
  final form = GlobalKey<FormState>();

  void _submit() {
    if (!form.currentState!.validate()) return;
    Navigator.pop(context, (bps: bps!, fee: fee!));
  }

  @override
  Widget build(BuildContext context) {
    final trainer = widget.trainer;
    return AlertDialog(
      scrollable: true,
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      title: const Text('정산 기준 설정'),
      content: Form(
        key: form,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              '${trainer.name} · ${monthLabel(widget.month)}부터',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 8),
            const Text('다음 기준을 설정할 때까지 적용합니다. 이미 확정한 달은 유지됩니다.'),
            const SizedBox(height: 16),
            TextFormField(
              initialValue: trainer.bps == null ? '' : rateLabel(trainer.bps!),
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              decoration: const InputDecoration(
                labelText: '판매 인센티브율',
                suffixText: '%',
              ),
              onChanged: (v) => setState(() => bps = parseRate(v)),
              validator: (v) => parseRate(v ?? '') == null
                  ? '0~100 사이로 소수 둘째 자리까지 입력해 주세요.'
                  : null,
            ),
            const SizedBox(height: 12),
            _MoneyField(
              label: '회당 수업료',
              initial: trainer.fee,
              onChange: (v) => setState(() => fee = v),
            ),
            const SizedBox(height: 16),
            // 실제 확정은 서버에서 같은 기준으로 다시 계산한다.
            if (bps != null && fee != null)
              Text(
                '이번 달 계산액  ${won(trainer.sales * bps! ~/ 10000 + trainer.lessons * fee!)}',
                style: Theme.of(context).textTheme.titleSmall,
              )
            else
              const Text('지급하지 않는 항목에는 0을 입력해 주세요.'),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('취소'),
        ),
        FilledButton(onPressed: _submit, child: const Text('기준 저장')),
      ],
    );
  }
}

class CorrectionDialog extends StatefulWidget {
  const CorrectionDialog({super.key, required this.item, required this.report});
  final SettlementItem item;
  final Settlement report;
  @override
  State<CorrectionDialog> createState() => _CorrectionDialogState();
}

class _CorrectionDialogState extends State<CorrectionDialog> {
  late String? trainerId = widget.item.trainerId;
  late int? price = widget.item.price;
  final form = GlobalKey<FormState>();

  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    return AlertDialog(
      scrollable: true,
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      title: Text(item.sale ? '판매 실적 정정' : '수업 진행자 정정'),
      content: Form(
        key: form,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              '${item.member} · ${formatKoreanDate(item.date)} ${formatHm(item.date)}',
            ),
            const SizedBox(height: 12),
            Text(
              item.sale
                  ? '정산과 매출 집계에 반영합니다. 원계약 금액과 현재 담당자는 유지됩니다.'
                  : '대강한 경우 실제 수업을 진행한 트레이너를 선택하세요. 수업 기록의 작성자는 유지됩니다.',
            ),
            const SizedBox(height: 18),
            DropdownButtonFormField<String>(
              initialValue: item.trainerId,
              isExpanded: true,
              decoration: InputDecoration(labelText: item.role),
              items: [
                for (final t in widget.report.trainers)
                  DropdownMenuItem(
                    value: t.id,
                    child: Text(
                      t.name + (t.inactive ? ' (활동 중지)' : ''),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
              ],
              validator: (v) => v == null ? '트레이너를 선택해 주세요.' : null,
              onChanged: (id) => setState(() => trainerId = id),
            ),
            if (item.sale) ...[
              const SizedBox(height: 12),
              _MoneyField(
                label: '정산용 판매액',
                initial: item.price,
                onChange: (v) => setState(() => price = v),
              ),
            ],
            const SizedBox(height: 12),
            const Text('변경 전후 내역과 처리자가 기록됩니다.'),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('취소'),
        ),
        FilledButton(
          onPressed: trainerId == item.trainerId && price == item.price
              ? null
              : () {
                  if (!form.currentState!.validate()) return;
                  Navigator.pop(context, (trainerId: trainerId!, price: price));
                },
          child: const Text('정정 저장'),
        ),
      ],
    );
  }
}

class _MoneyField extends StatelessWidget {
  const _MoneyField({
    required this.label,
    required this.initial,
    required this.onChange,
  });
  final String label;
  final int? initial;
  final ValueChanged<int?> onChange;
  @override
  Widget build(BuildContext context) => TextFormField(
    initialValue: initial?.toString() ?? '',
    keyboardType: TextInputType.number,
    decoration: InputDecoration(labelText: label, suffixText: '원'),
    onChanged: (v) => onChange(parseWon(v)),
    validator: (v) =>
        parseWon(v ?? '') == null ? '0~2,147,483,647원 사이의 정수를 입력해 주세요.' : null,
  );
}

class CloseSettlementDialog extends StatelessWidget {
  const CloseSettlementDialog({super.key, required this.report});
  final Settlement report;
  @override
  Widget build(BuildContext context) {
    final action = report.closed ? '확정 취소' : '정산 확정';
    return AlertDialog(
      scrollable: true,
      title: Text('${monthLabel(report.month)} $action'),
      content: Text(
        report.closed
            ? '기존 확정본은 이력으로 보관합니다. 현재 실적과 정산 기준으로 다시 계산하므로 금액이 달라질 수 있습니다.'
            : '판매액 ${won(report.sales)} · 수업 ${report.lessons}회\n정산액 ${won(report.total)}\n\n현재 내역과 금액을 고정합니다. 실제 송금은 별도로 진행해 주세요.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('돌아가기'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, true),
          child: Text(action),
        ),
      ],
    );
  }
}
