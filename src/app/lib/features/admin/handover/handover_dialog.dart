import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'handover_providers.dart';
import 'handover_repository.dart';

/// 후보를 자동으로 고르지 않는다. 명단 첫 사람에게 실수로 인계하는 일을 막는다.
class HandoverDialog extends ConsumerStatefulWidget {
  const HandoverDialog({
    super.key,
    required this.member,
    required this.candidates,
    required this.repository,
  });
  final HandoverMember member;
  final List<HandoverTrainer> candidates;
  final HandoverRepository repository;

  @override
  ConsumerState<HandoverDialog> createState() => _HandoverDialogState();
}

class _HandoverDialogState extends ConsumerState<HandoverDialog> {
  HandoverTrainer? _next;
  bool _busy = false;
  String? _error;

  Future<void> _confirm() async {
    final next = _next;
    if (next == null || _busy || _error != null) return;
    setState(() => _busy = true);
    try {
      await widget.repository.transfer(widget.member, next.id);
      if (!mounted ||
          ref.read(handoverRepositoryProvider) != widget.repository) {
        return;
      }
      refreshAfterHandover(ref, widget.member.id);
      Navigator.pop(context, next.name);
    } catch (error) {
      if (!mounted) return;
      // 통신이 끊겨 성공 응답만 놓쳤을 수 있으므로 기존 정보로 두 번 제출하지 않는다.
      setState(() {
        _busy = false;
        _error = error is HandoverFailure
            ? error.message
            : '결과를 확인하지 못했습니다. 변경 이력을 확인해 주세요.';
      });
      ref.invalidate(handoverOverviewProvider);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (ref.watch(handoverRepositoryProvider) != widget.repository) {
      return AlertDialog(
        title: const Text('계정이 변경되었습니다'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('닫기'),
          ),
        ],
      );
    }
    final member = widget.member;
    final next = _next;
    return PopScope(
      canPop: !_busy,
      child: AlertDialog(
        scrollable: true,
        title: const Text('담당 트레이너 변경'),
        content: SizedBox(
          width: 400,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(member.name, style: Theme.of(context).textTheme.titleMedium),
              Text('현재 담당  ${member.trainer}'),
              Text(member.summary),
              const SizedBox(height: 18),
              DropdownButtonFormField<HandoverTrainer>(
                isExpanded: true,
                decoration: const InputDecoration(labelText: '새 담당 트레이너'),
                hint: const Text('트레이너 선택'),
                items: [
                  for (final trainer in widget.candidates)
                    DropdownMenuItem(
                      value: trainer,
                      child: Text(
                        trainer.name,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
                onChanged: _busy || _error != null
                    ? null
                    : (value) => setState(() => _next = value),
              ),
              const SizedBox(height: 16),
              const Text(
                '회원 정보와 삭제되지 않은 모든 계약, 잔여 횟수, 수업 기록, 신청·확정 예약을 함께 넘깁니다.',
              ),
              const SizedBox(height: 8),
              const Text(
                '비공개 메모, 과거 대화, 개인 운동, 측정·체형 기록과 사진·영상은 공유하지 않습니다. '
                '새 담당자는 수업 전 회원에게 주의사항을 다시 확인해 주세요.',
              ),
              const SizedBox(height: 8),
              const Text(
                '이전 담당자의 미발송 안내는 취소됩니다. 내일 확정 수업의 미발송 초안은 '
                '새 담당자 이름으로 다시 준비하며, 이미 발송했거나 직접 취소한 안내는 제외합니다.',
              ),
              if (!member.linked) ...[
                const SizedBox(height: 8),
                const Text('미연결 회원의 초대 코드는 새로 발급됩니다.'),
              ],
              if (member.bookings > 0) ...[
                const SizedBox(height: 8),
                const Text('예약 시각은 그대로 유지됩니다. 새 담당자의 근무 여부를 확인해 주세요.'),
              ],
              if (next != null) ...[
                const SizedBox(height: 16),
                Text(
                  '${member.trainer} → ${next.name}',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ],
              if (_error != null) ...[
                const SizedBox(height: 12),
                Text(
                  _error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: _busy ? null : () => Navigator.pop(context),
            child: Text(_error == null ? '취소' : '목록으로'),
          ),
          if (_error == null)
            FilledButton(
              onPressed: next == null || _busy ? null : _confirm,
              child: Text(_busy ? '인계 중' : '인수인계 확정'),
            ),
        ],
      ),
    );
  }
}
