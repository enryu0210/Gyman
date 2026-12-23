import 'package:flutter/material.dart';

import '../settlements/settlement.dart';
import 'operating_expense.dart';

class ExpenseForm extends StatefulWidget {
  const ExpenseForm({
    super.key,
    required this.month,
    required this.book,
    this.entry,
  });
  final DateTime month;
  final ExpenseBook book;
  final ExpenseEntry? entry;
  @override
  State<ExpenseForm> createState() => _ExpenseFormState();
}

class _ExpenseFormState extends State<ExpenseForm> {
  final form = GlobalKey<FormState>();
  late ExpenseCategory category =
      widget.entry?.category ?? ExpenseCategory.rent;
  late bool fixed = widget.entry?.fixed ?? category.defaultFixed;
  late String? trainer = widget.entry?.trainerId;
  late final title = TextEditingController(
    text: widget.entry?.trainerId == null ? widget.entry?.title : null,
  );
  late final amount = TextEditingController(
    text: widget.entry?.amount.toString(),
  );

  @override
  void dispose() {
    title.dispose();
    amount.dispose();
    super.dispose();
  }

  void _submit() {
    if (!form.currentState!.validate()) return;
    final isSalary = category == ExpenseCategory.salary;
    Navigator.pop(
      context,
      ExpenseChange(
        widget.entry == null ? ExpenseAction.create : ExpenseAction.edit,
        id: widget.entry?.id,
        category: category,
        title: isSalary ? null : title.text.trim(),
        trainerId: isSalary ? trainer : null,
        fixed: isSalary || fixed,
        amount: parseWon(amount.text),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isSalary = category == ExpenseCategory.salary;
    final entry = widget.entry;
    final staff = widget.book.staff;
    return AlertDialog(
      scrollable: true,
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
      title: Text(entry == null ? '운영비 추가' : '운영비 수정'),
      content: Form(
        key: form,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('${monthLabel(widget.month)} · 선택한 달에만 반영됩니다.'),
            const SizedBox(height: 16),
            DropdownButtonFormField<ExpenseCategory>(
              initialValue: category,
              isExpanded: true,
              decoration: const InputDecoration(labelText: '비용 분류'),
              items: [
                for (final c in ExpenseCategory.values)
                  DropdownMenuItem(value: c, child: Text(c.label)),
              ],
              onChanged: (value) {
                if (value == null || value == category) return;
                setState(() {
                  category = value;
                  fixed = category.defaultFixed;
                });
              },
            ),
            const SizedBox(height: 12),
            if (isSalary) ...[
              DropdownButtonFormField<String>(
                initialValue: staff.containsKey(trainer) ? trainer : null,
                isExpanded: true,
                decoration: const InputDecoration(labelText: '트레이너'),
                items: [
                  for (final t in staff.entries)
                    DropdownMenuItem(
                      value: t.key,
                      child: Text(t.value, overflow: TextOverflow.ellipsis),
                    ),
                ],
                onChanged: (v) => setState(() => trainer = v),
                validator: (v) {
                  if (v == null) return '소속 트레이너를 선택해 주세요.';
                  if (widget.book.entries.any(
                    (e) => e.trainerId == v && e.id != entry?.id,
                  )) {
                    return '이미 기본급을 등록한 트레이너입니다.';
                  }
                  return null;
                },
              ),
              const SizedBox(height: 8),
              const Text('기본급은 월 1건의 고정비입니다. 인센티브와 수업료는 정산에서 가져오므로 제외하세요.'),
            ] else ...[
              TextFormField(
                controller: title,
                maxLength: 80,
                decoration: const InputDecoration(
                  labelText: '항목 이름',
                  hintText: '예) 본관 임대료',
                  counterText: '',
                ),
                validator: (v) =>
                    (v ?? '').trim().isEmpty ? '항목 이름을 입력해 주세요.' : null,
              ),
              const SizedBox(height: 12),
              SegmentedButton<bool>(
                showSelectedIcon: false,
                segments: const [
                  ButtonSegment(value: true, label: Text('고정비')),
                  ButtonSegment(value: false, label: Text('변동비')),
                ],
                selected: {fixed},
                onSelectionChanged: (s) => setState(() => fixed = s.single),
              ),
              const SizedBox(height: 8),
              Text(
                fixed ? '매출과 무관한 비용입니다.' : '매출에 비례한다고 가정해 손익분기점을 계산합니다.',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
            const SizedBox(height: 14),
            TextFormField(
              controller: amount,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(
                labelText: '월 비용',
                suffixText: '원',
              ),
              validator: (v) => (parseWon(v ?? '') ?? 0) > 0
                  ? null
                  : '1~2,147,483,647원 사이로 입력해 주세요.',
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('취소'),
        ),
        FilledButton(onPressed: _submit, child: const Text('비용 저장')),
      ],
    );
  }
}

class ExpenseConfirmation extends StatelessWidget {
  const ExpenseConfirmation({
    super.key,
    required this.month,
    required this.action,
    this.entry,
    this.copyable = const [],
  });
  final DateTime month;
  final ExpenseAction action;
  final ExpenseEntry? entry;
  final List<ExpenseEntry> copyable;

  @override
  Widget build(BuildContext context) {
    final (title, message, button) = switch (action) {
      ExpenseAction.copy => (
        '전월 고정비 가져오기',
        '이미 입력한 항목과 활동 중지된 트레이너의 기본급은 제외했습니다. 아래 비용을 이번 달에 복사합니다.',
        '${copyable.length}건 가져오기',
      ),
      ExpenseAction.delete => (
        '운영비 삭제',
        '${entry!.title} · ${won(entry!.amount)}\n선택한 달에서만 삭제합니다.',
        '삭제',
      ),
      ExpenseAction.zero => (
        '운영비 0원 확인',
        '추가 운영비 없이 트레이너 정산 비용만 반영해 손익을 계산합니다.',
        '0원 확인',
      ),
      ExpenseAction.reset => (
        '0원 확인 취소',
        '운영비를 입력하기 전까지 손익 계산을 보류합니다.',
        '확인 취소',
      ),
      _ => throw StateError('확인할 수 없는 작업입니다.'),
    };
    return AlertDialog(
      scrollable: true,
      title: Text(title),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            monthLabel(month),
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 8),
          Text(message),
          if (action == ExpenseAction.copy) ...[
            const Divider(height: 24),
            for (final e in copyable)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(
                  '${e.category.label} · ${e.title}\n${won(e.amount)}',
                ),
              ),
            Text(
              '합계 ${won(copyable.fold<int>(0, (s, e) => s + e.amount))}',
              style: Theme.of(context).textTheme.titleMedium,
            ),
          ],
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('돌아가기'),
        ),
        FilledButton(
          onPressed: () =>
              Navigator.pop(context, ExpenseChange(action, id: entry?.id)),
          child: Text(button),
        ),
      ],
    );
  }
}
