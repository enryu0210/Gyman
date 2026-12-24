import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../security/account_security.dart';
import 'auth_providers.dart';
import 'role_repository.dart';

/// 계정의 업무 범위가 바뀌므로 가입자와 겸직자 모두에게 실제 센터명을 보여 준다.
Future<bool> confirmStaffInvite(
  BuildContext context,
  String center, {
  required bool trainer,
}) async =>
    await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(trainer ? '트레이너 초대 수락' : '센터 관리자 초대 수락'),
        scrollable: true,
        content: Text(
          trainer
              ? '$center\n\n이 센터의 트레이너로 등록됩니다. 첫 접속 때 근무 시간을 설정한 뒤 회원과 수업을 관리할 수 있습니다. 초대를 수락할까요?'
              : '$center\n\n이 센터의 회원과 PT 매출을 확인하고 규정과 문의를 관리할 수 있습니다. 초대를 수락할까요?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: const Text('취소'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: const Text('수락하기'),
          ),
        ],
      ),
    ) ??
    false;

Future<void> acceptStaffCode(
  BuildContext context,
  WidgetRef ref,
  String code,
) async {
  final messenger = ScaffoldMessenger.of(context);
  void notify(String message) {
    if (!context.mounted) return;
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  try {
    // 로그인 직후 첫 인증 이벤트가 도착하기 전의 빈 값을 미가입으로 오해하지 않는다.
    final user = await ref.read(authStateProvider.future);
    if (!context.mounted) return;
    final email = user?.email;
    if (email == null || email.isEmpty) {
      notify('초대를 받은 이메일로 로그인해 주세요.');
      return;
    }
    final repository = ref.read(roleRepositoryProvider);
    final center = await repository.previewStaffInvite(code, email);
    if (!context.mounted ||
        ref.read(authStateProvider).asData?.value?.id != user?.id) {
      return;
    }
    if (center == null) {
      notify('이메일과 초대 코드가 일치하는지, 사용 기한이 남았는지 확인해 주세요.');
      return;
    }
    final trainer = RoleRepository.isTrainerCode(code);
    if (!await confirmStaffInvite(context, center, trainer: trainer)) return;
    if (!context.mounted ||
        ref.read(authStateProvider).asData?.value?.id != user?.id) {
      return;
    }
    final id = await repository.acceptStaffInvite(code);
    if (!context.mounted) return;
    if (id == null) {
      notify('초대를 수락하지 못했습니다. 계정의 소속과 초대 상태를 확인해 주세요.');
      return;
    }
    ref.invalidate(accountCheckProvider);
    ref.invalidate(currentRoleInfoProvider);
    notify(trainer ? '$center 트레이너로 등록되었습니다.' : '$center 관리자 권한이 연결되었습니다.');
  } catch (_) {
    notify('초대 상태를 확인하지 못했습니다. 다시 로그인해 확인해 주세요.');
  }
}

Future<void> showStaffInvite(
  BuildContext context,
  WidgetRef ref, {
  required bool trainer,
}) async {
  var code = '';
  final value = await showDialog<String>(
    context: context,
    builder: (dialog) => AlertDialog(
      title: Text(trainer ? '트레이너 초대' : '센터 관리자 초대'),
      scrollable: true,
      content: TextField(
        autofocus: true,
        obscureText: true,
        autocorrect: false,
        enableSuggestions: false,
        textCapitalization: TextCapitalization.characters,
        decoration: InputDecoration(
          labelText: trainer ? '트레이너 초대 코드' : '관리자 초대 코드',
          hintText: trainer ? 'TRN-' : 'ADM-',
        ),
        onChanged: (text) => code = text.trim(),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialog),
          child: const Text('취소'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(dialog, code),
          child: const Text('센터 확인'),
        ),
      ],
    ),
  );
  if (value == null || !context.mounted) return;
  if (!(trainer
      ? RoleRepository.isTrainerCode(value)
      : RoleRepository.isAdminCode(value))) {
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(const SnackBar(content: Text('초대 코드 종류를 확인해 주세요.')));
    return;
  }
  await acceptStaffCode(context, ref, value);
}
