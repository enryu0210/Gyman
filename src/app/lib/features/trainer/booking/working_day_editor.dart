import 'package:flutter/material.dart';

import '../../../domain/booking_hours.dart';
import '../../../domain/today_schedule.dart' show kDefaultSessionDuration;

/// 같은 요일 안에서만 변경할 수 있게 근무 시간과 휴게 시간을 함께 편집한다.
class WorkingDayEditor extends StatelessWidget {
  const WorkingDayEditor({
    super.key,
    required this.hours,
    required this.onChanged,
    required this.onCopy,
  });

  final WorkingHours hours;
  final ValueChanged<WorkingHours>? onChanged;
  final VoidCallback? onCopy;

  @override
  Widget build(BuildContext context) {
    final pause = hours.rest;
    final suggestion = hours.suggestedBreak;
    final earliestEnd = hours.start + kDefaultSessionDuration.inMinutes;
    // 근무 구간을 바꿀 때 사용자가 정한 휴게 시간을 예고 없이 지우거나 옮기지 않는다.
    final lastStart = pause != null && pause.start < lastBookingStart
        ? pause.start
        : lastBookingStart;
    final firstEnd = pause != null && pause.end > earliestEnd
        ? pause.end
        : earliestEnd;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _fields(
            context,
            _time('시작', hours.start, 0, lastStart, hours.withStart),
            _time(
              '종료',
              hours.end,
              firstEnd,
              endOfDay,
              (end) => WorkingHours(hours.start, end, rest: pause),
            ),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('휴게 시간'),
            subtitle: suggestion == null
                ? const Text('수업과 휴게 시간을 합쳐 최소 60분이 필요해요.')
                : pause == null
                ? null
                : const Text('근무 시간을 이 구간 밖으로 옮기려면 먼저 휴게 시간을 꺼 주세요.'),
            value: pause != null,
            onChanged: onChanged == null || suggestion == null && pause == null
                ? null
                : (enabled) =>
                      onChanged!(hours.withBreak(enabled ? suggestion : null)),
          ),
          if (pause != null) ...[
            _fields(
              context,
              _time(
                '휴게 시작',
                pause.start,
                hours.start,
                hours.end - bookingStep,
                (start) => hours.withBreak(
                  WorkBreak(
                    start,
                    start < pause.end ? pause.end : start + bookingStep,
                  ),
                ),
              ),
              _time(
                '휴게 종료',
                pause.end,
                pause.start + bookingStep,
                hours.end,
                (end) => hours.withBreak(WorkBreak(pause.start, end)),
              ),
            ),
            if (!hours.canBook)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  '휴게 시간 전이나 후에 50분 수업이 가능하도록 조정해 주세요.',
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
          ],
          TextButton.icon(
            onPressed: hours.canBook ? onCopy : null,
            icon: const Icon(Icons.copy_outlined, size: 18),
            label: const Text('다른 요일에 복사'),
          ),
        ],
      ),
    );
  }

  Widget _fields(BuildContext context, Widget start, Widget end) {
    // 글자 크기를 키웠을 때도 시각과 단위가 잘리지 않게 좁은 폭에서는 세로로 배치한다.
    return LayoutBuilder(
      builder: (_, constraints) {
        if (constraints.maxWidth <
            MediaQuery.textScalerOf(context).scale(240)) {
          return Column(children: [start, const SizedBox(height: 12), end]);
        }
        return Row(
          children: [
            Expanded(child: start),
            const SizedBox(width: 12),
            Expanded(child: end),
          ],
        );
      },
    );
  }

  Widget _time(
    String label,
    int minute,
    int first,
    int last,
    WorkingHours Function(int) update,
  ) {
    return DropdownButtonFormField<int>(
      key: ValueKey((label, minute)),
      isExpanded: true,
      menuMaxHeight: 320,
      decoration: InputDecoration(labelText: label),
      initialValue: minute,
      items: [
        for (var m = first; m <= last; m += bookingStep)
          DropdownMenuItem(value: m, child: Text(minuteLabel(m))),
      ],
      onChanged: onChanged == null
          ? null
          : (value) {
              if (value != null) onChanged!(update(value));
            },
    );
  }
}
