import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/util/date_format_ko.dart';
import '../settlements/settlement.dart';
import 'member_payment.dart';

class PaymentDirectory extends StatefulWidget {
  const PaymentDirectory(this.book, {super.key});
  final PaymentBook book;
  @override
  State<PaymentDirectory> createState() => _PaymentDirectoryState();
}

class _PaymentDirectoryState extends State<PaymentDirectory> {
  final search = TextEditingController();
  @override
  void dispose() {
    search.dispose();
    super.dispose();
  }

  PaymentFilter filter = PaymentFilter.all;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final book = widget.book;
    final query = search.text.trim().toLowerCase();
    final members = book.members
        .where((m) => m.matches(filter) && m.name.toLowerCase().contains(query))
        .toList();
    return ListView.builder(
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: const EdgeInsets.fromLTRB(16, 6, 16, 32),
      itemCount: members.length + 1,
      itemBuilder: (context, index) {
        if (index != 0) return _MemberTile(members[index - 1], filter);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Card(
              margin: EdgeInsets.zero,
              color: AppTheme.ink,
              child: Padding(
                padding: const EdgeInsets.all(18),
                child: DefaultTextStyle(
                  style: theme.textTheme.bodyMedium!.copyWith(
                    color: AppTheme.onInk,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Wrap(
                        alignment: WrapAlignment.spaceBetween,
                        spacing: 8,
                        children: [
                          const Text('센터 전체 미수금'),
                          Text(
                            '${formatKoreanDate(book.today)} 기준',
                            style: const TextStyle(color: Colors.white70),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Text(
                        won(book.outstanding),
                        style: theme.textTheme.headlineMedium?.copyWith(
                          color: Colors.white,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const Divider(height: 24, color: Colors.white24),
                      Wrap(
                        alignment: WrapAlignment.spaceBetween,
                        spacing: 8,
                        children: [
                          Text(
                            '연체 ${book.members.where((m) => m.overdue > 0).length}명',
                          ),
                          Text(
                            won(book.overdue),
                            style: const TextStyle(fontWeight: FontWeight.bold),
                          ),
                        ],
                      ),
                      if (book.unconfirmed > 0) ...[
                        const SizedBox(height: 6),
                        Text(
                          '수납 미확인 ${book.unconfirmed}건은 합계에서 제외했습니다.',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: Colors.white70,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: search,
              decoration: const InputDecoration(
                hintText: '회원 이름 검색',
                prefixIcon: Icon(Icons.search),
              ),
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: 8),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (final item in PaymentFilter.values)
                    Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: ChoiceChip(
                        labelPadding: const EdgeInsets.symmetric(horizontal: 4),
                        showCheckmark: false,
                        label: Text(item.label),
                        selected: filter == item,
                        onSelected: (_) => setState(() => filter = item),
                      ),
                    ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 10),
              child: Text(
                '회원 ${members.length}명',
                style: theme.textTheme.titleSmall,
              ),
            ),
            if (members.isEmpty) const Text('조건에 맞는 회원이 없습니다.'),
          ],
        );
      },
    );
  }
}

class _MemberTile extends StatelessWidget {
  const _MemberTile(this.member, this.filter);
  final MemberPayments member;
  final PaymentFilter filter;

  @override
  Widget build(BuildContext context) {
    final m = member;
    final theme = Theme.of(context);
    // 연체 계약과 다음 달 계약이 함께 있어도 선택한 조건에 맞는 날짜를 보여 준다.
    final date = switch (filter) {
      PaymentFilter.today => m.today,
      PaymentFilter.upcoming => m.dates.firstWhere((d) => d.isAfter(m.today)),
      _ => m.next,
    };
    final overdue = date?.isBefore(m.today) ?? false;
    final label = date == null
        ? null
        : overdue
        ? '연체'
        : date == m.today
        ? '오늘 예정'
        : '결제 예정';
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: InkWell(
        onTap: () => context.push('/admin/payments', extra: m.id),
        borderRadius: BorderRadius.circular(16),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 10, 14),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Wrap(
                      alignment: WrapAlignment.spaceBetween,
                      spacing: 6,
                      children: [
                        Text(m.displayName, style: theme.textTheme.titleMedium),
                        Text(
                          m.outstanding > 0
                              ? '미수 ${won(m.outstanding)}'
                              : m.unknown > 0
                              ? '수납 미확인'
                              : m.contracts.every((c) => c.archived)
                              ? '보관'
                              : '잔액 없음',
                          style: theme.textTheme.titleSmall,
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      m.unknown == m.contracts.length
                          ? '계약 ${m.contracts.length}건  ·  확인 필요'
                          : '계약 ${m.contracts.length}건  ·  순수납 ${won(m.net)}${m.unknown > 0 ? '  ·  미확인 ${m.unknown}건' : ''}',
                      style: theme.textTheme.bodySmall,
                    ),
                    if (m.outstanding > 0) ...[
                      const SizedBox(height: 5),
                      Text(
                        date == null
                            ? '예정일 미정'
                            : '$label  ${formatKoreanDate(date)}${overdue ? '  ·  ${won(m.overdue)}' : ''}',
                        style: theme.textTheme.labelMedium?.copyWith(
                          color: overdue ? theme.colorScheme.error : null,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 4),
              const Icon(Icons.chevron_right, size: 20),
            ],
          ),
        ),
      ),
    );
  }
}
