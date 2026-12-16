import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/async_state_views.dart';
import '../../../domain/booking_hours.dart';

/// 구간 버튼은 목록 안에서 이동만 한다. 경계에 있는 두 시간도 함께 비교할 수 있다.
class AvailableTimes extends StatefulWidget {
  const AvailableTimes({
    super.key,
    required this.result,
    required this.minutes,
    required this.selected,
    required this.onSelect,
    required this.onRefresh,
    required this.saving,
  });

  final AsyncValue<BookingAvailability> result;
  final List<int> minutes;
  final int? selected;
  final ValueChanged<int> onSelect;
  final VoidCallback onRefresh;
  final bool saving;

  @override
  State<AvailableTimes> createState() => _AvailableTimesState();
}

class _AvailableTimesState extends State<AvailableTimes> {
  final _anchors = {
    for (final label in ['오전', '오후', '저녁']) label: GlobalKey(),
  };

  String _period(int minute) => minute < 720
      ? '오전'
      : minute < 1080
      ? '오후'
      : '저녁';

  void _jump(String label) {
    final target = _anchors[label]?.currentContext;
    if (target != null) {
      Scrollable.ensureVisible(
        target,
        alignment: 0.15,
        duration: const Duration(milliseconds: 280),
        curve: Curves.easeOut,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    if (widget.result.isLoading) return const LinearProgressIndicator();
    if (widget.result.hasError) {
      return AppInlineError(
        message: '가능한 시간을 불러오지 못했습니다.',
        onRetry: widget.onRefresh,
      );
    }
    final first = <String, int>{};
    for (final minute in widget.minutes) {
      first.putIfAbsent(_period(minute), () => minute);
    }
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                '시작 시간',
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
            Text(
              'PT 50분',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            IconButton(
              tooltip: '가능한 시간 새로고침',
              onPressed: widget.saving ? null : widget.onRefresh,
              icon: const Icon(Icons.refresh, size: 20),
            ),
          ],
        ),
        if (!widget.result.requireValue.configured)
          const Text('트레이너가 아직 근무 시간을 등록하지 않았습니다. 담당 트레이너에게 문의해 주세요.')
        else if (widget.minutes.isEmpty)
          const Text('이 날짜에는 신청 가능한 시간이 없습니다. 다른 날짜를 선택해 주세요.')
        else ...[
          if (first.length > 1)
            Wrap(
              spacing: 8,
              children: [
                for (final label in first.keys)
                  TextButton.icon(
                    onPressed: () => _jump(label),
                    icon: const Icon(Icons.south, size: 15),
                    label: Text(label),
                  ),
              ],
            ),
          LayoutBuilder(
            builder: (context, constraints) {
              final minWidth =
                  MediaQuery.textScalerOf(context).scale(14) * 4 + 20;
              final columns = ((constraints.maxWidth + 8) / (minWidth + 8))
                  .floor()
                  .clamp(1, 6);
              final width =
                  (constraints.maxWidth - (columns - 1) * 8) / columns;
              return Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final m in widget.minutes)
                    SizedBox(
                      key: first[_period(m)] == m ? _anchors[_period(m)] : null,
                      width: width,
                      child: _TimeButton(
                        label: minuteLabel(m),
                        selected: widget.selected == m,
                        onPressed: widget.saving
                            ? null
                            : () => widget.onSelect(m),
                      ),
                    ),
                ],
              );
            },
          ),
        ],
      ],
    );
  }
}

class _TimeButton extends StatelessWidget {
  const _TimeButton({
    required this.label,
    required this.selected,
    required this.onPressed,
  });
  final String label;
  final bool selected;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Semantics(
      selected: selected,
      child: OutlinedButton(
        onPressed: onPressed,
        style: OutlinedButton.styleFrom(
          foregroundColor: selected ? AppTheme.ink : colors.onSurface,
          backgroundColor: selected ? AppTheme.volt : colors.surface,
          side: BorderSide(
            color: selected ? AppTheme.volt : colors.outlineVariant,
          ),
          minimumSize: const Size(0, 48),
          padding: const EdgeInsets.symmetric(vertical: 10),
          textStyle: AppTheme.figures.copyWith(
            fontFamily: Theme.of(context).textTheme.bodyMedium?.fontFamily,
            fontSize: 14,
          ),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            if (selected) const Icon(Icons.check, size: 14),
            Flexible(
              child: FittedBox(fit: BoxFit.scaleDown, child: Text(label)),
            ),
          ],
        ),
      ),
    );
  }
}
