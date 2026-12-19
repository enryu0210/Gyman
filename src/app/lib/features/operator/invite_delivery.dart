import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/util/date_format_ko.dart';
import 'center_invitation.dart';

class InviteDelivery extends StatefulWidget {
  const InviteDelivery({
    super.key,
    required this.invite,
    required this.center,
    required this.email,
    required this.onClose,
  });
  final IssuedInvite invite;
  final String center;
  final String email;
  final VoidCallback onClose;

  @override
  State<InviteDelivery> createState() => _InviteDeliveryState();
}

class _InviteDeliveryState extends State<InviteDelivery> {
  String? notice;

  Future<void> _compose() async {
    // 메일 앱을 열었다는 사실만으로 실제 발송 여부를 판단할 수 없다.
    var opened = false;
    try {
      opened = await launchUrl(
        widget.invite.mail(widget.center, widget.email),
        mode: LaunchMode.externalApplication,
      );
    } catch (_) {
      opened = false;
    }
    if (mounted) {
      setState(
        () => notice = opened
            ? '메일 앱에서 발송 여부를 확인해 주세요.'
            : '메일 앱을 열 수 없습니다. 초대장을 복사해 지정한 수신자에게 전달해 주세요.',
      );
    }
  }

  Future<void> _copy() async {
    try {
      await Clipboard.setData(
        ClipboardData(text: widget.invite.message(widget.center)),
      );
      if (mounted) setState(() => notice = '초대장을 복사했습니다. 지정한 수신자에게만 전달해 주세요.');
    } catch (_) {
      if (mounted) setState(() => notice = '복사하지 못했습니다. 위 코드를 길게 눌러 복사해 주세요.');
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('초대장 전달'),
    insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
    scrollable: true,
    content: SizedBox(
      width: 390,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(widget.center, style: Theme.of(context).textTheme.titleMedium),
          Text(widget.email),
          const SizedBox(height: 18),
          SelectableText(
            widget.invite.code,
            style: Theme.of(context).textTheme.titleSmall,
          ),
          const SizedBox(height: 8),
          Text('${formatKoreanDateTime(widget.invite.expiresAt)}까지 유효'),
          const SizedBox(height: 12),
          const Text('코드는 이 화면에서만 볼 수 있어요. 메일 앱에서 보내기를 눌러야 전달됩니다.'),
          const SizedBox(height: 16),
          FilledButton.icon(
            onPressed: _compose,
            icon: const Icon(Icons.mail_outline),
            label: const Text('초대 메일 작성'),
          ),
          TextButton.icon(
            onPressed: _copy,
            icon: const Icon(Icons.copy),
            label: const Text('초대장 복사'),
          ),
          if (notice != null) Text(notice!),
        ],
      ),
    ),
    actions: [
      TextButton(onPressed: widget.onClose, child: const Text('초대 내역')),
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('닫기'),
      ),
    ],
  );
}
