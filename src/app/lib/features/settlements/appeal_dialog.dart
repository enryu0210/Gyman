import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../auth/auth_providers.dart';
import 'appeal_repository.dart';

// 답변과 이의 모두 작성 중 계정이 바뀌면 초안을 숨기고 저장을 차단한다.
Future<void> writeAppeal(
  BuildContext context,
  WidgetRef ref, {
  required String subject,
  required String id,
  int? itemIndex,
  bool reply = false,
}) async {
  final owner = ref.read(statementOwnerProvider);
  final scope = ref.read(managementScopeProvider);
  if (reply ? scope?.centerId == null : owner == null) return;
  final sent = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (_) => Consumer(
      builder: (context, ref, _) {
        final valid = reply
            ? ref.watch(managementScopeProvider) == scope
            : ref.watch(statementOwnerProvider) == owner;
        if (!valid) {
          return AlertDialog(
            title: const Text('로그인 계정이 변경되었습니다.'),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('닫기'),
              ),
            ],
          );
        }
        return _AppealForm(
          subject: subject,
          reply: reply,
          save: (message) async {
            final repository = ref.read(appealRepositoryProvider);
            if (reply) {
              await repository.answer(scope!.centerId!, id, message);
            } else {
              await repository.submit(id, itemIndex, message);
            }
          },
        );
      },
    ),
  );
  if (!context.mounted ||
      (reply
          ? ref.read(managementScopeProvider) != scope
          : ref.read(statementOwnerProvider) != owner)) {
    return;
  }
  // 응답만 유실됐을 수도 있어 창을 닫으면 서버 상태와 배지를 다시 맞춘다.
  if (sent == null) return;
  ref.invalidate(statementHistoryProvider);
  ref.invalidate(appealInboxProvider);
  ref.invalidate(pendingAppealCountProvider);
  if (sent) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(reply ? '답변을 등록했습니다.' : '센터에 이의를 접수했습니다.')),
    );
  }
}

class _AppealForm extends StatefulWidget {
  const _AppealForm({
    required this.subject,
    required this.reply,
    required this.save,
  });
  final String subject;
  final bool reply;
  final Future<void> Function(String message) save;
  @override
  State<_AppealForm> createState() => _AppealFormState();
}

class _AppealFormState extends State<_AppealForm> {
  String text = '';
  String? error;
  bool saving = false;
  bool reload = false;

  Future<void> _save() async {
    if (saving || reload || text.trim().isEmpty) return;
    setState(() {
      saving = true;
      error = null;
    });
    try {
      await widget.save(text.trim());
      if (mounted) Navigator.pop(context, true);
      return;
    } on PostgrestException catch (e) {
      error = switch (e.code) {
        'PT400' || 'PT409' => e.message,
        '42501' => '계정과 소속 센터 권한을 확인해 주세요.',
        _ => '저장 결과를 확인하지 못했습니다. 목록을 다시 확인해 주세요.',
      };
      reload = e.code != 'PT400';
    } catch (_) {
      error = '연결이 끊겼습니다. 다시 접수하기 전에 목록을 확인해 주세요.';
      reload = true;
    }
    if (mounted) setState(() => saving = false);
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !saving && !reload,
    child: AlertDialog(
      scrollable: true,
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      title: Text(widget.reply ? '이의 답변' : '정산 이의 제기'),
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(widget.subject, style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 12),
          Text(
            widget.reply
                ? '트레이너에게 답변이 공개됩니다. 금액을 수정하려면 해당 월의 정산을 다시 확정하세요.'
                : '소속 센터 관리자에게 전달됩니다. 회원 이름이나 연락처는 적지 마세요.',
          ),
          const SizedBox(height: 16),
          TextField(
            minLines: 4,
            maxLines: 7,
            maxLength: 1000,
            readOnly: saving || reload,
            onChanged: (value) => setState(() {
              text = value;
              error = null;
            }),
            decoration: InputDecoration(
              labelText: widget.reply ? '답변 내용' : '이의 사유',
              alignLabelWithHint: true,
              hintText: widget.reply
                  ? '확인 결과와 조치 내용을 알려 주세요.'
                  : '날짜, 금액, 확인할 내용을 적어 주세요.',
            ),
          ),
          if (error != null)
            Text(
              error!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
        ],
      ),
      actions: [
        if (reload)
          FilledButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('목록 다시 확인'),
          )
        else ...[
          TextButton(
            onPressed: saving ? null : () => Navigator.pop(context),
            child: const Text('취소'),
          ),
          FilledButton(
            onPressed: saving || text.trim().isEmpty ? null : _save,
            child: Text(
              saving
                  ? '저장 중'
                  : widget.reply
                  ? '답변 등록'
                  : '이의 접수',
            ),
          ),
        ],
      ],
    ),
  );
}
