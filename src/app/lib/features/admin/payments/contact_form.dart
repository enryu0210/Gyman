import 'package:flutter/material.dart';

import '../../../core/util/date_format_ko.dart';
import '../settlements/settlement.dart';
import 'member_payment.dart';
import 'payment_contact.dart';

class ContactForm extends StatefulWidget {
  const ContactForm(this.contract, this.today, {super.key});
  final PaymentContract contract;
  final DateTime today;
  @override
  State<ContactForm> createState() => _ContactFormState();
}

class _ContactFormState extends State<ContactForm> {
  final memo = TextEditingController();
  PaymentContact? get last => widget.contract.latestContact;
  ContactChannel channel = ContactChannel.phone;
  ContactResult result = ContactResult.reached;
  late DateTime date = widget.today;
  late DateTime? promised = last?.promised;
  // 지난 재연락일은 이번 연락으로 처리됐다고 보고 이후 일정만 이어받는다.
  late DateTime? followUp = last?.followUp?.isAfter(widget.today) == true
      ? last!.followUp
      : null;

  @override
  void dispose() {
    memo.dispose();
    super.dispose();
  }

  Future<void> _pick(
    String label,
    DateTime? current,
    ValueChanged<DateTime> update, {
    bool actual = false,
  }) async {
    final first = actual ? last?.date ?? DateTime(1) : date;
    final selected = await showDatePicker(
      context: context,
      helpText: label,
      confirmText: '선택',
      cancelText: '닫기',
      currentDate: widget.today,
      initialDate: current == null || current.isBefore(first)
          ? widget.today
          : current,
      firstDate: first,
      lastDate: actual ? widget.today : DateTime(9999, 12, 31),
    );
    if (mounted && selected != null) setState(() => update(selected));
  }

  Widget _schedule(
    String label,
    DateTime? current,
    ValueChanged<DateTime?> update,
  ) {
    return Row(
      children: [
        Expanded(
          child: OutlinedButton(
            onPressed: () => _pick(label, current, update),
            child: Text(
              '$label  ${current == null ? '선택' : formatKoreanDate(current)}',
            ),
          ),
        ),
        if (current != null)
          IconButton(
            tooltip: '$label 지우기',
            onPressed: () => setState(() => update(null)),
            icon: const Icon(Icons.close),
          ),
      ],
    );
  }

  void _save() {
    Navigator.pop(
      context,
      ContactChange.record(
        date: date,
        channel: channel,
        result: result,
        note: memo.text,
        promised: result == ContactResult.missed ? last?.promised : promised,
        followUp: followUp,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = widget.contract;
    return AlertDialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
      scrollable: true,
      title: const Text('연락 기록 추가'),
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            '${c.name} · 미수 ${won(c.outstanding)}',
            style: theme.textTheme.titleSmall,
          ),
          Text(
            'PT ${c.sessions}회  #${c.shortId}  ·  회원에게 발송되지 않습니다.',
            style: theme.textTheme.bodySmall,
          ),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            icon: const Icon(Icons.calendar_today_outlined, size: 16),
            onPressed: () => _pick('연락일', date, (value) {
              date = value;
              if (followUp?.isBefore(date) ?? false) followUp = null;
              if (promised != last?.promised &&
                  (promised?.isBefore(date) ?? false)) {
                promised = last?.promised;
              }
            }, actual: true),
            label: Text('연락일  ${formatKoreanDate(date)}'),
          ),
          const SizedBox(height: 10),
          DropdownButtonFormField<ContactChannel>(
            initialValue: channel,
            decoration: const InputDecoration(labelText: '연락 수단'),
            items: [
              for (final value in ContactChannel.values)
                DropdownMenuItem(value: value, child: Text(value.label)),
            ],
            onChanged: (value) {
              if (value != null) setState(() => channel = value);
            },
          ),
          const SizedBox(height: 12),
          SegmentedButton<ContactResult>(
            showSelectedIcon: false,
            segments: [
              for (final r in ContactResult.values)
                ButtonSegment(value: r, label: Text(r.label)),
            ],
            selected: {result},
            onSelectionChanged: (s) => setState(() => result = s.single),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: memo,
            maxLength: 500,
            decoration: const InputDecoration(
              labelText: '상담 내용',
              hintText: '예) 금요일 입금 예정',
              helperText: '계좌번호·건강 정보 등은 제외해 주세요.',
              helperMaxLines: 2,
            ),
          ),
          const SizedBox(height: 6),
          if (result == ContactResult.reached)
            _schedule('납부 약속일', promised, (d) => promised = d)
          else
            Text(
              last?.promised == null
                  ? '부재 시 새 납부 약속을 만들지 않습니다.'
                  : '납부 약속일 ${formatKoreanDate(last!.promised!)} 유지',
              style: theme.textTheme.bodySmall,
            ),
          _schedule('다음 연락일', followUp, (d) => followUp = d),
          Text(
            '납부 약속은 기존 결제 예정일과 연체 일수에 영향을 주지 않습니다.',
            style: theme.textTheme.bodySmall,
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('닫기'),
        ),
        FilledButton(onPressed: _save, child: const Text('연락 저장')),
      ],
    );
  }
}

class CancelContact extends StatelessWidget {
  const CancelContact(this.contact, {super.key});
  final PaymentContact contact;
  @override
  Widget build(BuildContext context) => AlertDialog(
    scrollable: true,
    title: const Text('최근 연락을 취소할까요?'),
    content: Text(
      '${contact.summary}\n\n오입력한 기록을 제외하고 직전 납부 약속과 연락 일정을 복원합니다. 결제 내역은 유지됩니다.',
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('닫기'),
      ),
      FilledButton(
        onPressed: () =>
            Navigator.pop(context, ContactChange.cancel(contact.id)),
        child: const Text('연락 취소 확인'),
      ),
    ],
  );
}
