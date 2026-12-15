import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/widgets/async_state_views.dart';
import '../../../domain/booking_hours.dart';
import '../../../domain/today_schedule.dart' show kDefaultSessionDuration;
import 'working_hours_repository.dart';

Future<void> showWorkingHours(BuildContext context) async {
  // 저장 직후 다시 열어도 이전 화면의 알림이 아래쪽 저장 버튼을 가리지 않게 한다.
  ScaffoldMessenger.of(context).hideCurrentSnackBar();
  final saved = await Navigator.of(
    context,
  ).push<bool>(MaterialPageRoute(builder: (_) => const WorkingHoursScreen()));
  if (saved == true && context.mounted) {
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(const SnackBar(content: Text('근무 시간을 저장했습니다.')));
  }
}

class WorkingHoursScreen extends ConsumerWidget {
  const WorkingHoursScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Scaffold(
      appBar: AppBar(title: const Text('요일별 근무 시간')),
      body: SafeArea(
        child: ref
            .watch(workingWeekProvider)
            .when(
              loading: () => const AppLoadingView(),
              error: (_, _) => AppErrorView(
                message: '근무 시간을 불러오지 못했습니다.',
                onRetry: () => ref.invalidate(workingWeekProvider),
              ),
              data: (week) => _WeekEditor(initial: week),
            ),
      ),
    );
  }
}

class _WeekEditor extends ConsumerStatefulWidget {
  const _WeekEditor({required this.initial});
  final List<WorkingHours?>? initial;

  @override
  ConsumerState<_WeekEditor> createState() => _WeekEditorState();
}

class _WeekEditorState extends ConsumerState<_WeekEditor> {
  static const _days = ['월요일', '화요일', '수요일', '목요일', '금요일', '토요일', '일요일'];
  // 휴무로 바꿨다가 저장 전에 다시 켜면 방금 입력한 값을 복원한다.
  late final _active = List.generate(7, (i) => widget.initial?[i] != null);
  late final _hours = List.generate(
    7,
    (i) => widget.initial?[i] ?? WorkingHours(9 * 60, 18 * 60),
  );
  bool _saving = false;
  bool _failed = false;

  Future<void> _save() async {
    if (_saving) return;
    setState(() {
      _saving = true;
      _failed = false;
    });
    try {
      final week = List.generate(7, (i) => _active[i] ? _hours[i] : null);
      await ref.read(workingHoursRepositoryProvider).saveWeek(week);
      if (mounted) Navigator.of(context).pop(true);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _failed = true;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (widget.initial == null)
                  const Text('아직 근무 시간이 없어 회원 신청이 중지되어 있습니다.'),
                const Text(
                  '근무할 요일을 켜 주세요. 회원은 근무 시간 안에 50분 수업이 끝나는 시간만 신청할 수 있습니다. 기존 예약은 유지됩니다.',
                ),
                const SizedBox(height: 12),
                for (var i = 0; i < 7; i++)
                  Card(
                    child: Column(
                      children: [
                        SwitchListTile(
                          title: Text(_days[i]),
                          subtitle: Text(_active[i] ? '근무' : '휴무'),
                          value: _active[i],
                          onChanged: _saving
                              ? null
                              : (v) => setState(() => _active[i] = v),
                        ),
                        if (_active[i])
                          Padding(
                            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                            child: Row(
                              children: [
                                _timeField(
                                  label: '시작',
                                  minute: _hours[i].start,
                                  first: 0,
                                  last: lastBookingStart,
                                  onChanged: (m) =>
                                      _hours[i] = _hours[i].withStart(m),
                                ),
                                const SizedBox(width: 12),
                                _timeField(
                                  label: '종료',
                                  minute: _hours[i].end,
                                  first:
                                      _hours[i].start +
                                      kDefaultSessionDuration.inMinutes,
                                  last: endOfDay,
                                  onChanged: (m) => _hours[i] = WorkingHours(
                                    _hours[i].start,
                                    m,
                                  ),
                                ),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ),
        if (_failed)
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 16),
            child: AppInlineError(message: '근무 시간을 저장하지 못했습니다. 다시 시도해 주세요.'),
          ),
        Padding(
          padding: const EdgeInsets.all(16),
          child: SizedBox(
            width: double.infinity,
            child: FilledButton(
              onPressed: _saving ? null : _save,
              child: Text(
                _saving
                    ? '저장 중'
                    : _active.contains(true)
                    ? '근무 시간 저장'
                    : '모든 요일 휴무로 저장',
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _timeField({
    required String label,
    required int minute,
    required int first,
    required int last,
    required ValueChanged<int> onChanged,
  }) {
    return Expanded(
      child: DropdownButtonFormField<int>(
        key: ValueKey((label, minute)),
        isExpanded: true,
        menuMaxHeight: 320,
        decoration: InputDecoration(labelText: label),
        initialValue: minute,
        items: [
          for (var m = first; m <= last; m += bookingStep)
            DropdownMenuItem(value: m, child: Text(minuteLabel(m))),
        ],
        onChanged: _saving
            ? null
            : (v) {
                if (v != null) setState(() => onChanged(v));
              },
      ),
    );
  }
}
