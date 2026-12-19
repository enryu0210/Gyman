import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/util/date_format_ko.dart';
import 'center_invitation.dart';
import 'invite_delivery.dart';
import 'operator_page.dart';
import 'operator_providers.dart';

class CenterInvitesDialog extends ConsumerStatefulWidget {
  const CenterInvitesDialog({
    super.key,
    required this.centerId,
    required this.centerName,
  });
  final String centerId;
  final String centerName;

  @override
  ConsumerState<CenterInvitesDialog> createState() =>
      _CenterInvitesDialogState();
}

class _CenterInvitesDialogState extends ConsumerState<CenterInvitesDialog> {
  final name = TextEditingController();
  final email = TextEditingController();
  IssuedInvite? issued;
  bool busy = false;
  String? error;

  @override
  void dispose() {
    name.dispose();
    email.dispose();
    super.dispose();
  }

  void refresh() => ref.invalidate(centerInvitesProvider(widget.centerId));

  Future<void> _save({AdminInvite? previous, bool cancel = false}) async {
    if (busy) return;
    final label = previous?.name ?? name.text.trim();
    final address = previous?.email ?? email.text.trim().toLowerCase();
    if (label.isEmpty || !isInviteEmail(address)) {
      setState(() => error = '관리자 이름과 이메일 주소를 확인해 주세요.');
      return;
    }
    if (previous != null) {
      final action = cancel ? '초대 취소' : '코드 재발급';
      final confirmed = await operatorDialog<bool>(
        context,
        ref,
        AlertDialog(
          title: Text(action),
          scrollable: true,
          content: Text('$address\n기존 코드는 즉시 사용할 수 없게 됩니다.'),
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
        ),
      );
      if (!mounted || confirmed != true) return;
    }
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final repository = ref.read(operatorRepositoryProvider);
      if (cancel) {
        await repository.cancelInvite(previous!.id);
      } else {
        final result = await repository.issueInvite(
          widget.centerId,
          label,
          address,
          replaceId: previous?.id,
        );
        if (!mounted) return;
        email.text = address;
        issued = result;
      }
    } on PostgrestException catch (e) {
      error = switch (e.code) {
        '23505' => '이 이메일로 대기 중인 초대가 있습니다. 기존 초대를 확인해 주세요.',
        'P1001' => '이미 관리 권한이 있거나 다른 업무 계정입니다. 같은 센터 트레이너만 겸직할 수 있습니다.',
        '42501' => '서비스 운영자 권한을 확인해 주세요.',
        '40001' => '이미 변경된 초대입니다. 목록을 확인해 주세요.',
        '22023' => '센터와 관리자 이름, 이메일을 확인해 주세요.',
        _ => '초대를 저장하지 못했습니다. 목록을 다시 확인해 주세요.',
      };
    } catch (_) {
      error = '저장 결과를 확인할 수 없습니다. 목록을 확인한 후 다시 시도해 주세요.';
    } finally {
      // 응답을 받지 못한 경우에도 DB에서 발급이 끝났을 수 있다.
      if (mounted) {
        refresh();
        setState(() => busy = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final current = issued;
    if (current != null) {
      return InviteDelivery(
        invite: current,
        center: widget.centerName,
        email: email.text,
        onClose: () => setState(() {
          issued = null;
          email.clear();
          name.clear();
        }),
      );
    }
    final data = ref.watch(centerInvitesProvider(widget.centerId));
    return PopScope(
      canPop: !busy,
      child: AlertDialog(
        insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
        title: const Text('센터 관리자 초대'),
        scrollable: true,
        content: SizedBox(
          width: 390,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                widget.centerName,
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 6),
              const Text(
                '이메일로 초대장을 전달해 주세요. 상대방이 72시간 안에 수락하면 이 센터의 관리자가 됩니다.',
              ),
              const SizedBox(height: 16),
              TextField(
                controller: name,
                enabled: !busy,
                maxLength: 50,
                textInputAction: TextInputAction.next,
                decoration: const InputDecoration(
                  labelText: '관리자 이름',
                  counterText: '',
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: email,
                enabled: !busy,
                keyboardType: TextInputType.emailAddress,
                autocorrect: false,
                enableSuggestions: false,
                decoration: const InputDecoration(labelText: '초대받을 이메일'),
              ),
              if (error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    error!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ),
              const SizedBox(height: 14),
              FilledButton.icon(
                onPressed: busy ? null : () => _save(),
                icon: const Icon(Icons.mail_outline),
                label: Text(busy ? '처리 중' : '초대장 만들기'),
              ),
              const Divider(height: 28),
              data.when(
                skipLoadingOnRefresh: false,
                loading: () => const LinearProgressIndicator(),
                error: (_, _) => TextButton(
                  onPressed: refresh,
                  child: const Text('초대 내역 다시 불러오기'),
                ),
                data: (result) => Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            '현재 관리자 ${result.managerCount}명',
                            style: Theme.of(context).textTheme.titleSmall,
                          ),
                        ),
                        IconButton(
                          tooltip: '내역 새로고침',
                          icon: const Icon(Icons.refresh),
                          onPressed: busy ? null : refresh,
                        ),
                      ],
                    ),
                    if (result.invites.isEmpty) const Text('아직 초대 내역이 없습니다.'),
                    for (final invite in result.invites) ...[
                      const Divider(height: 16),
                      Text('${invite.name} · ${invite.status.label}'),
                      Text(
                        invite.email,
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                      if (invite.status == InviteStatus.pending)
                        Text(
                          '${formatKoreanDateTime(invite.expiresAt)}까지 유효',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      if (invite.status == InviteStatus.pending)
                        Wrap(
                          alignment: WrapAlignment.end,
                          children: [
                            TextButton(
                              onPressed: busy
                                  ? null
                                  : () => _save(previous: invite, cancel: true),
                              child: const Text('초대 취소'),
                            ),
                            TextButton(
                              onPressed: busy
                                  ? null
                                  : () => _save(previous: invite),
                              child: const Text('재발급'),
                            ),
                          ],
                        ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: busy ? null : () => Navigator.pop(context),
            child: const Text('닫기'),
          ),
        ],
      ),
    );
  }
}
