import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../domain/booking_hours.dart';
import '../../auth/auth_providers.dart';
import '../dashboard/admin_dashboard_providers.dart';
import 'center_trainer.dart';
import 'center_trainer_repository.dart';

enum _Step { view, edit, confirm }

class TrainerDetails extends ConsumerStatefulWidget {
  const TrainerDetails({super.key, required this.trainer});
  final CenterTrainer trainer;
  @override
  ConsumerState<TrainerDetails> createState() => _TrainerDetailsState();
}

class _TrainerDetailsState extends ConsumerState<TrainerDetails> {
  CenterTrainer get trainer => widget.trainer;
  String get action => trainer.paused ? '활동 재개' : '활동 중지';
  final form = GlobalKey<FormState>();
  _Step step = _Step.view;
  String name = '';
  String? phone;
  String? error;
  bool busy = false;

  void _go(_Step next) => setState(() {
    step = next;
    error = null;
  });

  Future<void> _save() async {
    if (busy) return;
    if (step == _Step.edit) {
      if (!form.currentState!.validate()) return;
      form.currentState!.save();
    }
    final scope = ref.read(managementScopeProvider);
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final repository = ref.read(centerTrainerRepositoryProvider);
      if (step == _Step.edit) {
        await repository.edit(trainer.id, name, phone);
      } else {
        await repository.setPaused(trainer.id, !trainer.paused);
      }
      if (!mounted || scope != ref.read(managementScopeProvider)) return;
      Navigator.pop(context);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            step == _Step.edit
                ? '트레이너 정보를 저장했습니다.'
                : '${trainer.name} 님의 활동을 ${trainer.paused ? '재개' : '중지'}했습니다.',
          ),
        ),
      );
    } on PostgrestException catch (e) {
      error = switch (e.code) {
        'P1002' => '유효 계약이나 미결 수업이 있습니다. 명단을 다시 확인해 주세요.',
        '42501' => '담당 센터와 관리자 권한을 확인해 주세요.',
        '40001' => '상태가 변경됐습니다. 창을 닫고 다시 확인해 주세요.',
        '22023' => '이름과 연락처를 확인해 주세요.',
        _ => '저장하지 못했습니다. 잠시 후 다시 시도해 주세요.',
      };
    } catch (_) {
      error = '저장 결과를 확인하지 못했습니다. 명단을 다시 확인해 주세요.';
    } finally {
      // 네트워크 응답이 유실돼도 저장됐을 수 있으므로 두 화면에서 모두 다시 조회한다.
      if (mounted) {
        ref.invalidate(trainerRosterProvider);
        ref.invalidate(adminDashboardProvider);
        setState(() => busy = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final details = step == _Step.view;
    return PopScope(
      canPop: !busy,
      child: AlertDialog(
        insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
        scrollable: true,
        title: Text(switch (step) {
          _Step.view => trainer.name,
          _Step.edit => '트레이너 정보 수정',
          _Step.confirm => action,
        }),
        content: SizedBox(
          width: 390,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (details) ...[
                Text(trainer.phone ?? '연락처 미등록'),
                const SizedBox(height: 6),
                Text(
                  '담당 회원 ${trainer.activeMembers}명 · 승인 대기·예정 ${trainer.openSessions}건',
                ),
                const Divider(height: 28),
                Text('주간 근무 시간', style: theme.textTheme.titleMedium),
                const SizedBox(height: 8),
                if (trainer.week == null)
                  const Text('첫 접속 때 트레이너가 직접 설정합니다.')
                else
                  for (final (index, hours) in trainer.week!.indexed)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 3),
                      child: Row(
                        children: [
                          Text('${'월화수목금토일'[index]}요일'),
                          const Spacer(),
                          Text(
                            hours == null
                                ? '휴무'
                                : '${minuteLabel(hours.start)} – ${minuteLabel(hours.end)}',
                          ),
                        ],
                      ),
                    ),
                const Divider(height: 28),
                // 유효 계약이 없어도 미계약 회원의 담당자를 바꿀 수 있다.
                FilledButton.tonalIcon(
                  onPressed: () => Navigator.pop(context, true),
                  icon: const Icon(Icons.swap_horiz_rounded),
                  label: const Text('담당 회원 인수인계'),
                ),
                const SizedBox(height: 8),
                if (trainer.pauseBlock case final reason?)
                  Text(reason, style: theme.textTheme.bodySmall)
                else
                  OutlinedButton.icon(
                    onPressed: () => _go(_Step.confirm),
                    icon: Icon(
                      trainer.paused
                          ? Icons.play_circle_outline
                          : Icons.pause_circle_outline,
                    ),
                    label: Text(action),
                  ),
              ] else if (step == _Step.edit)
                _edit()
              else
                Text(
                  trainer.paused
                      ? '${trainer.name} 님의 활동을 재개할까요? 기존 근무 시간과 수업 이력으로 다시 업무를 시작할 수 있습니다.'
                      : '${trainer.name} 님의 활동을 중지할까요? 회원 정보와 수업에 대한 접근이 차단됩니다. 계정과 근무표, 수업 기록은 보존됩니다.',
                ),
              if (error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Text(
                    error!,
                    style: TextStyle(color: theme.colorScheme.error),
                  ),
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: busy
                ? null
                : () => details ? Navigator.pop(context) : _go(_Step.view),
            child: Text(details ? '닫기' : '돌아가기'),
          ),
          if (details && !trainer.paused)
            FilledButton(
              onPressed: () => _go(_Step.edit),
              child: const Text('정보 수정'),
            ),
          if (!details)
            FilledButton(
              onPressed: busy ? null : _save,
              child: Text(
                busy
                    ? '처리 중'
                    : step == _Step.edit
                    ? '저장'
                    : action,
              ),
            ),
        ],
      ),
    );
  }

  Widget _edit() => Form(
    key: form,
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        TextFormField(
          enabled: !busy,
          initialValue: trainer.name,
          maxLength: 50,
          decoration: const InputDecoration(
            labelText: '트레이너 이름',
            counterText: '',
          ),
          validator: (v) =>
              v == null || v.trim().isEmpty ? '이름을 입력해 주세요.' : null,
          onSaved: (v) => name = v!.trim(),
        ),
        const SizedBox(height: 14),
        TextFormField(
          enabled: !busy,
          initialValue: trainer.phone,
          keyboardType: TextInputType.phone,
          maxLength: 24,
          decoration: const InputDecoration(
            labelText: '연락처 (선택)',
            counterText: '',
          ),
          validator: (v) {
            final text = v?.trim() ?? '';
            if (text.isEmpty) return null;
            final digits = text.replaceAll(RegExp(r'[^0-9]'), '');
            if (!RegExp(r'^[+]?[0-9 ()-]+$').hasMatch(text) ||
                digits.length < 7 ||
                digits.length > 15) {
              return '전화번호를 확인해 주세요.';
            }
            return null;
          },
          onSaved: (v) => phone = v?.trim(),
        ),
      ],
    ),
  );
}
