import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';
import '../../core/util/date_format_ko.dart';

/// 양쪽 역할에서 같은 요일 위치를 유지한다. 조회하지 않은 날의 빈자리는 추측하지 않는다.
class BookingWeek extends StatelessWidget {
  const BookingWeek({
    super.key,
    required this.selected,
    required this.today,
    required this.first,
    required this.last,
    required this.onSelect,
    this.enabled = true,
  });

  final DateTime selected, today, first, last;
  final ValueChanged<DateTime> onSelect;
  final bool enabled;

  bool _allowed(DateTime day) =>
      enabled && !day.isBefore(first) && !day.isAfter(last);

  Future<void> _pickDate(BuildContext context) async {
    final day = await showDatePicker(
      context: context,
      initialDate: selected.isBefore(first) ? first : selected,
      currentDate: today,
      firstDate: first,
      lastDate: last,
      helpText: '수업 날짜 선택',
    );
    if (context.mounted && day != null) onSelect(day);
  }

  @override
  Widget build(BuildContext context) {
    final monday = DateUtils.addDaysToDate(selected, 1 - selected.weekday);
    final theme = Theme.of(context);
    final days = List.generate(7, (i) => DateUtils.addDaysToDate(monday, i));
    // 첫 주와 마지막 주에 일부 요일만 선택할 수 있어도 해당 주로 이동할 수 있다.
    final prev = DateUtils.addDaysToDate(selected, -7);
    final next = DateUtils.addDaysToDate(selected, 7);
    return Column(
      children: [
        Row(
          children: [
            Expanded(
              child: InkWell(
                onTap: enabled ? () => _pickDate(context) : null,
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Row(
                    children: [
                      const Icon(Icons.calendar_today_outlined, size: 18),
                      const SizedBox(width: 8),
                      Flexible(
                        child: Text(
                          '${selected.year}년 ${selected.month}월',
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            TextButton(
              onPressed: _allowed(today) ? () => onSelect(today) : null,
              child: const Text('오늘'),
            ),
            IconButton(
              tooltip: '이전 주',
              onPressed: enabled && monday.isAfter(first)
                  ? () => onSelect(prev.isBefore(first) ? first : prev)
                  : null,
              icon: const Icon(Icons.chevron_left),
            ),
            IconButton(
              tooltip: '다음 주',
              onPressed: enabled && days.last.isBefore(last)
                  ? () => onSelect(next.isAfter(last) ? last : next)
                  : null,
              icon: const Icon(Icons.chevron_right),
            ),
          ],
        ),
        LayoutBuilder(
          builder: (context, constraints) {
            final width = (constraints.maxWidth / 7).clamp(
              40.0,
              double.infinity,
            );
            return SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (final day in days)
                    SizedBox(
                      width: width,
                      child: _DayButton(
                        day: day,
                        selected: DateUtils.isSameDay(day, selected),
                        today: DateUtils.isSameDay(day, today),
                        onPressed: _allowed(day) ? () => onSelect(day) : null,
                      ),
                    ),
                ],
              ),
            );
          },
        ),
      ],
    );
  }
}

class _DayButton extends StatelessWidget {
  const _DayButton({
    required this.day,
    required this.selected,
    required this.today,
    required this.onPressed,
  });
  final DateTime day;
  final bool selected, today;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final foreground = selected
        ? AppTheme.ink
        : onPressed == null
        ? Theme.of(context).disabledColor
        : colors.onSurface;
    return Semantics(
      selected: selected,
      button: true,
      enabled: onPressed != null,
      label: formatKoreanDateHeader(day),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 2),
        child: Material(
          color: selected ? AppTheme.volt : Colors.transparent,
          borderRadius: BorderRadius.circular(12),
          child: InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: onPressed,
            child: ExcludeSemantics(
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Column(
                  children: [
                    Text(
                      '월화수목금토일'[day.weekday - 1],
                      style: TextStyle(fontSize: 12, color: foreground),
                    ),
                    const SizedBox(height: 2),
                    FittedBox(
                      child: Text(
                        '${day.day}',
                        style: AppTheme.figures.copyWith(
                          color: foreground,
                          fontSize: 17,
                          fontWeight: selected
                              ? FontWeight.w900
                              : FontWeight.w600,
                          decoration: today ? TextDecoration.underline : null,
                          decorationColor: foreground,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
