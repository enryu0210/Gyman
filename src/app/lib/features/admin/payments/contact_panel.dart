import 'package:flutter/material.dart';

import '../../../core/util/date_format_ko.dart';
import 'contact_form.dart';
import 'member_payment.dart';
import 'payment_contact.dart';

class ContactPanel extends StatelessWidget {
  const ContactPanel(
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
    final last = c.latestContact;
    final theme = Theme.of(context);
    final active = c.outstanding > 0;
    // 완납·전체 환불 후에도 상담 이력은 보존하되 이전 약속은 현재 일정에서 제외한다.
    if (c.archived || (!active && last == null)) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Divider(height: 20),
        Text('미수금 연락', style: theme.textTheme.titleSmall),
        const SizedBox(height: 6),
        if (last == null)
          const Text('아직 연락 기록이 없습니다.')
        else ...[
          _ContactDetail(last, showSchedule: active),
          if (c.contacts.length > 1)
            ExpansionTile(
              key: ValueKey(last.id),
              tilePadding: EdgeInsets.zero,
              title: Text(
                '이전 연락 ${c.contacts.length - 1}건',
                style: theme.textTheme.labelLarge,
              ),
              expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final entry in c.contacts.skip(1)) ...[
                  _ContactDetail(entry, showSchedule: true),
                  const SizedBox(height: 12),
                ],
              ],
            ),
        ],
        const SizedBox(height: 6),
        if (active)
          OutlinedButton.icon(
            onPressed: () => open(ContactForm(c, today)),
            icon: const Icon(Icons.add_comment_outlined, size: 18),
            label: const Text('연락 기록 추가'),
          ),
        if (last != null)
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(
              onPressed: () => open(CancelContact(last)),
              child: const Text('최근 연락 취소'),
            ),
          ),
      ],
    );
  }
}

class _ContactDetail extends StatelessWidget {
  const _ContactDetail(this.contact, {required this.showSchedule});
  final PaymentContact contact;
  final bool showSchedule;
  @override
  Widget build(BuildContext context) {
    final c = contact;
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(c.summary, style: theme.textTheme.labelLarge),
        Text('기록자  ${c.author}', style: theme.textTheme.bodySmall),
        if (c.note.isNotEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Text(c.note),
          ),
        if (showSchedule && c.promised != null)
          Text('납부 약속일  ${formatKoreanDate(c.promised!)}'),
        if (showSchedule && c.followUp != null)
          Text('다음 연락일  ${formatKoreanDate(c.followUp!)}'),
      ],
    );
  }
}
