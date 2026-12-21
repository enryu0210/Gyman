import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/util/date_format_ko.dart';
import '../settlements/settlement.dart';
import 'member_payment.dart';
import 'recovery_queue.dart';

class RecoveryDirectory extends StatefulWidget {
  const RecoveryDirectory(this.book, {super.key});
  final PaymentBook book;
  @override
  State<RecoveryDirectory> createState() => _RecoveryDirectoryState();
}

class _RecoveryDirectoryState extends State<RecoveryDirectory> {
  final search = TextEditingController();
  RecoveryFilter filter = RecoveryFilter.all;
  @override
  void dispose() {
    search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final book = widget.book;
    final queue = RecoveryQueue(book);
    final groups = queue.groups(filter, search.text);
    final total = groups
        .expand((items) => items)
        .fold<int>(0, (sum, item) => sum + item.contract.outstanding);
    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(16, 6, 16, 32),
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      itemCount: groups.length + 1,
      itemBuilder: (context, index) {
        if (index > 0) return _RecoveryMember(groups[index - 1]);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Card(
              color: AppTheme.ink,
              margin: EdgeInsets.zero,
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
                        spacing: 6,
                        children: [
                          const Text('센터 미수금'),
                          Text(
                            formatKoreanDate(book.today),
                            style: const TextStyle(color: Colors.white70),
                          ),
                        ],
                      ),
                      const SizedBox(height: 5),
                      Text(
                        won(book.outstanding),
                        style: theme.textTheme.headlineMedium?.copyWith(
                          color: Colors.white,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const Divider(color: Colors.white24, height: 22),
                      Wrap(
                        alignment: WrapAlignment.spaceBetween,
                        spacing: 8,
                        runSpacing: 6,
                        children: [
                          for (final f in [
                            RecoveryFilter.action,
                            RecoveryFilter.broken,
                            RecoveryFilter.soon,
                          ])
                            Text('${f.label} ${queue.count(f)}명'),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(height: 14),
            TextField(
              controller: search,
              onChanged: (_) => setState(() {}),
              decoration: const InputDecoration(
                hintText: '회원 이름 검색',
                prefixIcon: Icon(Icons.search),
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              children: [
                for (final f in RecoveryFilter.values)
                  ChoiceChip(
                    showCheckmark: false,
                    labelPadding: const EdgeInsets.symmetric(horizontal: 3),
                    label: Text(f.label),
                    selected: filter == f,
                    onSelected: (_) => setState(() => filter = f),
                  ),
              ],
            ),
            const SizedBox(height: 10),
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              spacing: 6,
              children: [
                Text('회원 ${groups.length}명', style: theme.textTheme.titleSmall),
                Text('해당 미수금 ${won(total)}', style: theme.textTheme.titleSmall),
              ],
            ),
            if (filter == RecoveryFilter.action)
              Text(
                '재연락일이 됐거나 납부 약속일·예정일이 지난 회원입니다. 당일도 포함합니다.',
                style: theme.textTheme.bodySmall,
              ),
            const SizedBox(height: 10),
            if (groups.isEmpty)
              Text(queue.items.isEmpty ? '확인된 미수금이 없습니다.' : '조건에 맞는 회원이 없습니다.'),
            if (book.unconfirmed > 0 && groups.isEmpty)
              TextButton(
                onPressed: () => context.push('/admin/payments'),
                child: Text('수납 미확인 ${book.unconfirmed}건 확인하기'),
              ),
          ],
        );
      },
    );
  }
}

class _RecoveryMember extends StatelessWidget {
  const _RecoveryMember(this.items);
  final List<RecoveryItem> items;

  @override
  Widget build(BuildContext context) {
    final member = items.first.member;
    void showContract(RecoveryItem item) => context.push(
      '/admin/receivables',
      extra: {'member': member.id, 'contract': item.contract.id},
    );
    final theme = Theme.of(context);
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 10, 6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              spacing: 6,
              children: [
                InkWell(
                  onTap: () => showContract(items.first),
                  child: Text(
                    member.displayName,
                    style: theme.textTheme.titleMedium,
                  ),
                ),
                if (items.first.contactedToday)
                  const Text('오늘 연락함')
                else if (items.any((e) => e.needsContact))
                  DecoratedBox(
                    decoration: BoxDecoration(
                      color: AppTheme.volt,
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 3,
                      ),
                      child: Text(
                        '연락 필요',
                        style: theme.textTheme.labelMedium?.copyWith(
                          color: AppTheme.ink,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
            for (final (i, item) in items.indexed) ...[
              if (i > 0) const Divider(),
              InkWell(
                onTap: () => showContract(item),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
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
                                Text(
                                  item.dueLabel,
                                  style: theme.textTheme.titleSmall?.copyWith(
                                    color: (item.days ?? 0) > 0
                                        ? theme.colorScheme.error
                                        : null,
                                  ),
                                ),
                                Text(
                                  won(item.contract.outstanding),
                                  style: theme.textTheme.titleSmall,
                                ),
                              ],
                            ),
                            const SizedBox(height: 4),
                            Text(
                              'PT ${item.contract.sessions}회${item.due == null ? '' : '  ·  예정일 ${formatKoreanDate(item.due!)}'}',
                              style: theme.textTheme.bodySmall,
                            ),
                            Text(
                              item.last?.summary ?? '연락 기록 없음',
                              style: theme.textTheme.bodySmall,
                            ),
                            if (item.promiseLabel != null)
                              Text(
                                item.promiseLabel!,
                                style: theme.textTheme.labelMedium?.copyWith(
                                  color: item.broken
                                      ? theme.colorScheme.error
                                      : null,
                                ),
                              ),
                            if (item.followUpLabel != null)
                              Text(
                                item.followUpLabel!,
                                style: theme.textTheme.labelMedium,
                              ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      const Icon(Icons.chevron_right, size: 20),
                    ],
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
