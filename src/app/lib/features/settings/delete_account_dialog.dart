/// 회원 탈퇴 다이얼로그 — 사유 선택 + 데이터 처리 안내 + 확인.
///
/// 진입점: `Future<bool?> showDeleteAccountDialog(context)` — 탈퇴 성공 시 true.
/// 성공하면 컨트롤러가 로그아웃까지 하므로, 라우터가 /login 으로 보낸다.
///
/// 운톡 불만 #1(탈퇴 불가) 해결 — "탈퇴까지 3탭 이내, 데이터 처리 명확 안내".
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../domain/deletion_reasons.dart';
import 'settings_providers.dart';

Future<bool?> showDeleteAccountDialog(BuildContext context) {
  return showDialog<bool>(
    context: context,
    builder: (_) => const _DeleteAccountDialog(),
  );
}

class _DeleteAccountDialog extends ConsumerStatefulWidget {
  const _DeleteAccountDialog();

  @override
  ConsumerState<_DeleteAccountDialog> createState() =>
      _DeleteAccountDialogState();
}

class _DeleteAccountDialogState extends ConsumerState<_DeleteAccountDialog> {
  String _reason = deletionReasons.first.code;
  final _detailCtrl = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _detailCtrl.dispose();
    super.dispose();
  }

  Future<void> _confirm() async {
    FocusScope.of(context).unfocus();
    setState(() => _error = null);
    await ref
        .read(deleteAccountControllerProvider.notifier)
        .deleteAccount(reason: _reason, detail: _detailCtrl.text);
    if (!mounted) return;
    final state = ref.read(deleteAccountControllerProvider);
    if (state.hasError) {
      final err = state.error;
      setState(
        () => _error = err is Exception
            ? err
                  .toString()
                  .replaceFirst('SettingsFailure(', '')
                  .replaceFirst(')', '')
            : '탈퇴 처리에 실패했습니다. 잠시 후 다시 시도해 주세요.',
      );
      return;
    }
    // 성공 — 컨트롤러가 로그아웃했고, 라우터가 /login 으로 보낸다.
    Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final busy = ref.watch(deleteAccountControllerProvider).isLoading;

    return AlertDialog(
      title: const Text('회원 탈퇴'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // 데이터 처리 안내 — 무엇이 지워지고 무엇이 남는지 둘 다 밝힌다(분쟁 방지).
            //
            // "남는 것"까지 쓰는 이유: 트레이너가 촬영한 영상·인바디는 탈퇴해도
            // 남는데, 이를 알리지 않으면 "다 지워지는 줄 알았다"는 분쟁이 된다.
            // 반대로 채팅은 **트레이너 화면에서도** 사라지므로(서버 FK 제약상
            // 반쪽 대화를 남길 수 없음) 되돌릴 수 없다는 것을 미리 알려야 한다.
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: colors.errorContainer,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(
                '탈퇴하면 이름·연락처 등 개인정보는 즉시 익명 처리되어 복구할 수 없습니다.\n'
                '계정이 삭제되며 다시 로그인할 수 없습니다.\n\n'
                '함께 삭제되는 것\n'
                '· 트레이너와 주고받은 대화 전체 — 트레이너 화면에서도 사라집니다\n'
                '· 양쪽의 채팅 사진과 회원 운동 일지 (다른 대화가 사용하는 트레이너 사진은 제외)\n'
                '· AI 안내 초안의 별도 원본과 호출 이력\n\n'
                '남는 것\n'
                '· 트레이너가 기록한 수업 내용·계약·영상·인바디·메모\n'
                '· 안내 본문과 검수·발송·읽음 기록\n'
                '  (트레이너의 관리 자료라 보존되며, 회원 정보는 익명 처리됩니다)',
                style: Theme.of(
                  context,
                ).textTheme.bodySmall?.copyWith(color: colors.onErrorContainer),
              ),
            ),
            const SizedBox(height: 16),
            Text('탈퇴 사유', style: Theme.of(context).textTheme.titleSmall),
            const SizedBox(height: 4),
            // 사유 선택 — RadioGroup 으로 감싸고 자식엔 value 만(CLAUDE.md Flutter 3.32+).
            // 비활성화는 IgnorePointer 로(RadioGroup.onChanged 는 non-null 시그니처).
            IgnorePointer(
              ignoring: busy,
              child: RadioGroup<String>(
                groupValue: _reason,
                onChanged: (v) => setState(() => _reason = v ?? _reason),
                child: Column(
                  children: [
                    for (final r in deletionReasons)
                      RadioListTile<String>(
                        value: r.code,
                        title: Text(r.label),
                        contentPadding: EdgeInsets.zero,
                        dense: true,
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _detailCtrl,
              enabled: !busy,
              minLines: 2,
              maxLines: 4,
              maxLength: 1000,
              decoration: const InputDecoration(
                labelText: '의견 (선택)',
                hintText: '개선에 참고할 의견을 남겨 주세요',
                border: OutlineInputBorder(),
              ),
            ),
            if (_error != null) ...[
              const SizedBox(height: 4),
              Text(_error!, style: TextStyle(color: colors.error)),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: busy ? null : () => Navigator.of(context).pop(false),
          child: const Text('취소'),
        ),
        FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: colors.error,
            foregroundColor: colors.onError,
          ),
          onPressed: busy ? null : _confirm,
          child: busy
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Text('탈퇴하기'),
        ),
      ],
    );
  }
}
