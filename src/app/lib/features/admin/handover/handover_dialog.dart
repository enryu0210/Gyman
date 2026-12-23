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
  HandoverSchedule? _schedule;
  bool _previewFailed = false;
  int _request = 0;

  // 연달아 후보를 바꾸면 이전 담당자에 대한 늦은 응답은 무시한다.
  Future<void> _select(HandoverTrainer? next) async {
    final request = ++_request;
    setState(() {
      _next = next;
      _schedule = null;
      _previewFailed = false;
    });
    if (next == null || widget.member.bookings == 0) return;
    try {
      final result = await widget.repository.schedule(widget.member, next.id);
      if (mounted && request == _request) setState(() => _schedule = result);
    } catch (_) {
      if (mounted && request == _request) setState(() => _previewFailed = true);
    }
  }

  bool get _canConfirm =>
      _next != null &&
      !_busy &&
      _error == null &&
      (widget.member.bookings == 0 || _schedule?.hasConflict == false);

  Future<void> _confirm() async {
    final next = _next;
    if (next == null || !_canConfirm) return;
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
      refreshAfterHandover(ref, widget.member.id);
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
        insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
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
                onChanged: _busy || _error != null ? null : _select,
              ),
              if (next != null && member.bookings > 0) ...[
                const SizedBox(height: 12),
                _ScheduleSummary(
                  schedule: _schedule,
                  failed: _previewFailed,
                  retry: () => _select(next),
                ),
              ],
              const Divider(height: 26),
              const Text(
                '회원 정보와 모든 유효·종료 계약, 잔여 횟수, 수업 기록, 신청·확정 예약을 함께 넘깁니다.',
              ),
              const SizedBox(height: 8),
              const Text('비공개 메모, 과거 대화, 개인 운동, 측정·체형 기록과 사진·영상은 공유하지 않습니다.'),
              const SizedBox(height: 8),
              const Text(
                '미발송 안내는 취소하고 내일 수업 안내는 새 담당자 이름으로 다시 준비합니다. 발송·직접 취소한 건은 제외합니다.',
              ),
              if (!member.linked) ...[
                const SizedBox(height: 8),
                const Text('미연결 회원의 초대 코드는 새로 발급됩니다.'),
              ],
              if (member.bookings > 0) ...[
                const SizedBox(height: 8),
                const Text('기존 예약 시각은 그대로 유지됩니다.'),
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
              onPressed: _canConfirm ? _confirm : null,
              child: Text(_busy ? '인계 중' : '인수인계 확정'),
            ),
        ],
      ),
    );
  }
}

// 겹치는 수업만 인계를 차단한다. 기존 예약은 근무표를 바꾸기 전에 잡혔을 수도 있다.
class _ScheduleSummary extends StatelessWidget {
  const _ScheduleSummary({
    required this.schedule,
    required this.failed,
    required this.retry,
  });
  final HandoverSchedule? schedule;
  final bool failed;
  final VoidCallback retry;

  @override
  Widget build(BuildContext context) {
    if (failed) {
      return Column(
        children: [
          const Text('일정을 확인할 수 없습니다. 다시 시도하거나 회원 목록을 새로고침해 주세요.'),
          TextButton(onPressed: retry, child: const Text('일정 다시 확인')),
        ],
      );
    }
    final result = schedule;
    if (result == null) return const LinearProgressIndicator();
    if (result.warnings.isEmpty) {
      return const Text('예약이 근무 시간에 맞고 겹치는 수업이 없습니다.');
    }
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          result.hasConflict
              ? '수업이 겹칩니다. 예약을 조정하거나 다른 담당자를 선택해 주세요.'
              : '새 담당자와 아래 예약을 확인해 주세요.',
          style: theme.textTheme.titleSmall?.copyWith(
            color: result.hasConflict ? theme.colorScheme.error : null,
          ),
        ),
        for (final warning in result.warnings)
          Text(
            '${warning.time} · ${warning.issue.label}',
            style: theme.textTheme.bodySmall,
          ),
      ],
    );
  }
}
