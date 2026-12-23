import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../legal/legal_content.dart';
import 'sensitive_consent.dart';
import 'settings_repository.dart';

class SensitiveConsentTile extends ConsumerStatefulWidget {
  const SensitiveConsentTile({super.key});

  @override
  ConsumerState<SensitiveConsentTile> createState() =>
      _SensitiveConsentTileState();
}

class _SensitiveConsentTileState extends ConsumerState<SensitiveConsentTile> {
  bool _busy = false;

  Future<void> _confirm(SensitiveConsent current) async {
    if (_busy) return;
    setState(() => _busy = true);
    final agree = !current.agreed;
    var acceptedTerms = false;
    try {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => StatefulBuilder(
          builder: (context, update) {
            return AlertDialog(
              scrollable: true,
              title: Text(agree ? '건강정보 처리에 동의할까요?' : '건강정보 동의를 철회할까요?'),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    agree
                        ? '$kSensitiveConsentSummary\n\n기존 기록도 다시 지도에 활용할 수 있습니다. 보유 기간은 개인정보 처리방침 제4항에서 확인하세요.'
                        : '부상 이력, 신체 측정값, 체형 사진, 수업 영상, 통증·컨디션을 새로 기록할 수 없습니다. 새 AI 초안에도 해당 항목을 사용하지 않습니다.\n\n기존 기록은 자동 삭제되지 않습니다. 삭제는 설정의 문의하기에서 요청하세요.',
                  ),
                  const SizedBox(height: 12),
                  const Text('예약과 채팅은 계속 이용할 수 있고 AI 사용 설정은 그대로 유지됩니다.'),
                  if (current.needsRegistration)
                    CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      value: acceptedTerms,
                      onChanged: (v) => update(() => acceptedTerms = v == true),
                      title: const Text('[필수] 이용약관과 개인정보 처리방침에 동의합니다.'),
                      subtitle: const Text(
                        '가입 동의 기록이 없습니다. 설정의 약관·정책에서 내용을 확인해 주세요.',
                      ),
                    ),
                ],
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(context, false),
                  child: const Text('취소'),
                ),
                FilledButton(
                  onPressed: current.needsRegistration && !acceptedTerms
                      ? null
                      : () => Navigator.pop(context, true),
                  child: Text(agree ? '동의하기' : '철회하기'),
                ),
              ],
            );
          },
        ),
      );
      if (!mounted || confirmed != true) return;
      var message = agree ? '건강정보 처리에 동의했습니다.' : '건강정보 동의를 철회했습니다.';
      try {
        await ref
            .read(sensitiveConsentRepositoryProvider)
            .change(
              current,
              agree: agree,
              acceptedRequiredTerms: acceptedTerms,
            );
      } on SettingsFailure catch (e) {
        message = e.message;
      } catch (_) {
        message = '변경 여부를 확인할 수 없습니다. 연결 후 동의 상태를 다시 확인해 주세요.';
      }
      if (!mounted) return;
      // 타임아웃 뒤에 서버가 처리했을 수도 있으므로 성공과 실패 모두 다시 조회한다.
      ref.invalidate(mySensitiveConsentProvider);
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(message)));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(mySensitiveConsentProvider);
    const title = Text('건강정보(민감정보) 처리 동의');
    const icon = Icon(Icons.health_and_safety_outlined);
    if (state.isLoading) {
      return const ListTile(
        leading: icon,
        title: title,
        subtitle: Text('확인 중…'),
      );
    }
    final current = state.asData?.value;
    if (current == null) {
      return ListTile(
        leading: icon,
        title: title,
        subtitle: const Text('상태를 불러오지 못했습니다.'),
        trailing: OutlinedButton(
          onPressed: () => ref.invalidate(mySensitiveConsentProvider),
          child: const Text('재시도'),
        ),
      );
    }
    final (status, action, date) = switch (current) {
      SensitiveConsent(agreed: true) => ('동의함', '철회', current.agreedAt),
      SensitiveConsent(withdrawnAt: final DateTime time) => (
        '철회함',
        '재동의',
        time,
      ),
      _ => ('미동의', '동의', null),
    };
    return ListTile(
      leading: icon,
      title: title,
      subtitle: Text(
        date == null
            ? status
            : '$status · ${DateFormat('yyyy.MM.dd').format(date)}',
      ),
      trailing: OutlinedButton(
        onPressed: _busy ? null : () => _confirm(current),
        child: Text(action),
      ),
    );
  }
}
