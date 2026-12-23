import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/util/date_format_ko.dart';
import 'operator_page.dart';
import 'center_invites_dialog.dart';
import 'operator_repository.dart';

class OperatorCenters extends ConsumerStatefulWidget {
  const OperatorCenters({super.key});

  @override
  ConsumerState<OperatorCenters> createState() => _OperatorCentersState();
}

class _OperatorCentersState extends ConsumerState<OperatorCenters> {
  String query = '';
  bool overdueOnly = false;

  @override
  Widget build(BuildContext context) => OperatorPage(
    title: '센터 및 구독',
    body: (data, busy) {
      final results = data.centers
          .where(
            (c) =>
                c.name.toLowerCase().contains(query.trim().toLowerCase()) &&
                (!overdueOnly || c.payment == Payment.overdue),
          )
          .toList();
      return ListView.builder(
        padding: const EdgeInsets.all(16),
        itemCount: results.length + 1,
        itemBuilder: (context, i) {
          if (i == 0) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextFormField(
                  initialValue: query,
                  decoration: const InputDecoration(
                    hintText: '센터명 검색',
                    prefixIcon: Icon(Icons.search),
                  ),
                  onChanged: (value) => setState(() => query = value),
                ),
                const SizedBox(height: 8),
                Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  spacing: 8,
                  children: [
                    FilterChip(
                      label: const Text('연체만 보기'),
                      selected: overdueOnly,
                      onSelected: (value) =>
                          setState(() => overdueOnly = value),
                    ),
                    TextButton.icon(
                      icon: const Icon(Icons.add),
                      label: const Text('센터 등록'),
                      onPressed: busy ? null : _addCenter,
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                if (results.isEmpty) const Text('해당하는 센터가 없습니다.'),
              ],
            );
          }
          final center = results[i - 1];
          return Card(
            margin: const EdgeInsets.only(bottom: 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ListTile(
                  title: Text(center.name),
                  subtitleTextStyle: Theme.of(context).textTheme.bodySmall
                      ?.copyWith(
                        color: center.payment == Payment.overdue
                            ? Theme.of(context).colorScheme.error
                            : Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                  subtitle: Text(
                    center.revision == null
                        ? '구독 기록 없음'
                        : '${center.subscription!.label} · ${center.payment!.label}',
                  ),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: busy ? null : () => _record(center),
                ),
                const Divider(height: 1),
                TextButton.icon(
                  icon: const Icon(Icons.person_add_alt_1_outlined, size: 18),
                  label: const Text('관리자 초대'),
                  onPressed: busy
                      ? null
                      : () => _invites(center.id, center.name),
                ),
              ],
            ),
          );
        },
      );
    },
  );

  Future<void> _addCenter() async {
    final name = await operatorDialog<String>(
      context,
      ref,
      const OperatorInput(
        title: '센터 등록',
        label: '센터명',
        maxLength: 80,
        note: '지점명을 포함해 입력해 주세요. 등록 후 바로 센터 관리자를 초대할 수 있습니다.',
      ),
    );
    if (name == null || !mounted) return;
    String? centerId;
    await saveOperation(context, ref, (repo) async {
      centerId = await repo.addCenter(name);
    });
    if (!mounted || centerId == null) return;
    // 다음 단계가 열리므로 이전 작업 알림이 초대창 뒤에 남지 않도록 한다.
    ScaffoldMessenger.of(context).hideCurrentSnackBar();
    setState(() {
      overdueOnly = false;
      query = '';
    });
    await _invites(centerId!, name);
  }

  Future<void> _invites(String id, String name) async {
    await operatorDialog<void>(
      context,
      ref,
      CenterInvitesDialog(centerId: id, centerName: name),
    );
  }

  Future<void> _record(ServiceCenter center) async {
    final selection = await operatorDialog<(Subscription, Payment)>(
      context,
      ref,
      _SubscriptionDialog(center),
    );
    if (selection == null || !mounted) return;
    await saveOperation(
      context,
      ref,
      (repo) => repo.recordSubscription(center, selection.$1, selection.$2),
    );
  }
}

class _SubscriptionDialog extends StatefulWidget {
  const _SubscriptionDialog(this.center);
  final ServiceCenter center;

  @override
  State<_SubscriptionDialog> createState() => _SubscriptionDialogState();
}

class _SubscriptionDialogState extends State<_SubscriptionDialog> {
  // 최초 등록 때 두 값을 모두 직접 고르게 해 미확인 수납 내역이 만들어지지 않게 한다.
  late Subscription? subscription = widget.center.subscription;
  late Payment? payment = widget.center.payment;

  @override
  Widget build(BuildContext context) {
    final center = widget.center;
    final changed =
        subscription != center.subscription || payment != center.payment;
    return AlertDialog(
      scrollable: true,
      title: Text(center.name),
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (center.recordedAt != null)
            Text('최근 기록 ${formatKoreanDateTime(center.recordedAt!)}'),
          const SizedBox(height: 8),
          const Text('상태를 기록해도 실제 결제·환불이나 이용 제한은 발생하지 않습니다.'),
          const SizedBox(height: 16),
          DropdownButtonFormField<Subscription>(
            initialValue: subscription,
            isExpanded: true,
            decoration: const InputDecoration(labelText: '구독 상태'),
            items: [
              for (final s in Subscription.values)
                DropdownMenuItem(value: s, child: Text(s.label)),
            ],
            onChanged: (value) => setState(() => subscription = value),
          ),
          const SizedBox(height: 16),
          DropdownButtonFormField<Payment>(
            initialValue: payment,
            isExpanded: true,
            decoration: const InputDecoration(labelText: '수납 상태'),
            items: [
              for (final p in Payment.values)
                DropdownMenuItem(value: p, child: Text(p.label)),
            ],
            onChanged: (value) => setState(() => payment = value),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('취소'),
        ),
        FilledButton(
          onPressed: !changed || subscription == null || payment == null
              ? null
              : () => Navigator.pop(context, (subscription!, payment!)),
          child: const Text('기록 저장'),
        ),
      ],
    );
  }
}
