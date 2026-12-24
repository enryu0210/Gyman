import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../auth/auth_providers.dart';
import 'member_providers.dart';

/// 명단을 열 때 초대 코드를 내려받지 않는다. 발급한 창에서만 한 번 보여 준다.
class MemberInvitation extends ConsumerWidget {
  const MemberInvitation({
    super.key,
    required this.memberId,
    required this.memberName,
  });
  final String memberId;
  final String memberName;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // 세션 복원이 끝나기 전에는 다른 계정의 초대를 처리하지 않는다.
    final actor = ref.watch(authStateProvider).asData?.value?.id;
    return OutlinedButton.icon(
      icon: const Icon(Icons.mail_outline, size: 18),
      label: const Text('회원 초대 관리'),
      onPressed: actor == null
          ? null
          : () {
              showDialog<void>(
                context: context,
                barrierDismissible: false,
                builder: (_) => _InvitationDialog(
                  memberId: memberId,
                  name: memberName,
                  actor: actor,
                ),
              );
            },
    );
  }
}

class _InvitationDialog extends ConsumerStatefulWidget {
  const _InvitationDialog({
    required this.memberId,
    required this.name,
    required this.actor,
  });
  final String memberId;
  final String name;
  final String actor;

  @override
  ConsumerState<_InvitationDialog> createState() => _InvitationDialogState();
}

class _InvitationDialogState extends ConsumerState<_InvitationDialog> {
  final _email = TextEditingController();
  bool _busy = false;
  String? _code;
  String? _message;

  @override
  void dispose() {
    _email.dispose();
    super.dispose();
  }

  Future<void> _submit({required bool cancel}) async {
    if (_busy) return;
    final address = _email.text.trim();
    if (!cancel &&
        (address.length > 254 ||
            !RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(address))) {
      setState(() => _message = '회원이 가입할 이메일을 입력해 주세요.');
      return;
    }
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      final repo = ref.read(memberRepositoryProvider);
      if (cancel) {
        await repo.cancelInvitation(widget.memberId);
        if (mounted) {
          setState(() {
            _code = null;
            _message = '초대를 취소했습니다. 이전 코드는 사용할 수 없습니다.';
          });
        }
      } else {
        final issued = await repo.issueInvitation(widget.memberId, address);
        if (mounted &&
            ref.read(authStateProvider).asData?.value?.id == widget.actor) {
          setState(() => _code = issued);
        }
      }
    } catch (_) {
      // 응답에는 계정이나 요청 정보가 있을 수 있으므로 사용자에게 원문을 보여 주지 않는다.
      if (mounted) {
        setState(() => _message = '처리할 수 없습니다. 담당 회원과 동의 상태를 다시 확인해 주세요.');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _copy() async {
    final code = _code;
    if (code == null) return;
    try {
      await Clipboard.setData(ClipboardData(text: code));
      if (mounted) setState(() => _message = '복사했습니다. 지정한 회원에게만 전달해 주세요.');
    } catch (_) {
      if (mounted) setState(() => _message = '코드를 선택해 직접 복사해 주세요.');
    }
  }

  @override
  Widget build(BuildContext context) {
    // 계정이 바뀌는 즉시 이전 계정의 주소와 코드를 화면에서 제외한다.
    if (ref.watch(authStateProvider).asData?.value?.id != widget.actor) {
      return AlertDialog(
        title: const Text('다시 로그인해 주세요.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('닫기'),
          ),
        ],
      );
    }
    return AlertDialog(
      scrollable: true,
      title: Text('${widget.name} 회원 초대'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (_code == null) ...[
            const Text(
              '초대받은 이메일을 인증한 회원만 72시간 안에 한 번 연결할 수 있습니다. 새 코드를 발급하면 이전 코드는 만료됩니다.',
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _email,
              enabled: !_busy,
              autocorrect: false,
              enableSuggestions: false,
              keyboardType: TextInputType.emailAddress,
              decoration: const InputDecoration(labelText: '회원 가입 이메일'),
            ),
            const SizedBox(height: 8),
            const Text('메일은 자동으로 발송되지 않습니다.'),
          ] else ...[
            Text('${_email.text.trim()} 계정 전용입니다. 창을 닫으면 코드를 다시 볼 수 없습니다.'),
            const SizedBox(height: 12),
            SelectableText(
              _code!,
              style: const TextStyle(fontFamily: 'monospace'),
            ),
          ],
          if (_message != null)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(_message!),
            ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => _submit(cancel: true),
          child: const Text('초대 취소'),
        ),
        TextButton(
          onPressed: _busy ? null : () => Navigator.pop(context),
          child: const Text('닫기'),
        ),
        FilledButton(
          onPressed: _busy
              ? null
              : (_code == null ? () => _submit(cancel: false) : _copy),
          child: Text(_code == null ? '새 코드 발급' : '코드 복사'),
        ),
      ],
    );
  }
}
