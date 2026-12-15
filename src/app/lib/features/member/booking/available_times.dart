import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/widgets/async_state_views.dart';
import '../../../domain/booking_hours.dart';
import '../../booking/booking_time.dart';

/// 최대 140개인 시작 시각을 시간대별로 나눠 작은 화면에서도 선택하기 쉽게 한다.
class AvailableTimes extends StatefulWidget {
  const AvailableTimes({
    super.key,
    required this.result,
    required this.day,
    required this.minutes,
    required this.selected,
    required this.onSelect,
    required this.onRefresh,
    required this.saving,
  });

  final AsyncValue<BookingAvailability> result;
  final DateTime day;
  final List<int> minutes;
  final int? selected;
  final ValueChanged<int?> onSelect;
  final VoidCallback onRefresh;
  final bool saving;

  @override
  State<AvailableTimes> createState() => _AvailableTimesState();
}

class _AvailableTimesState extends State<AvailableTimes> {
  int? _hour;

  @override
  Widget build(BuildContext context) {
    if (widget.result.isLoading) return const LinearProgressIndicator();
    if (widget.result.hasError) {
      return AppInlineError(
        message: '가능한 시간을 불러오지 못했습니다.',
        onRetry: widget.onRefresh,
      );
    }
    final hours = widget.minutes.map((m) => m ~/ 60).toSet();
    final hour = hours.contains(_hour) ? _hour : hours.firstOrNull;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                '신청 가능한 시간',
                style: Theme.of(context).textTheme.titleSmall,
              ),
            ),
            IconButton(
              tooltip: '가능한 시간 새로고침',
              onPressed: widget.saving ? null : widget.onRefresh,
              icon: const Icon(Icons.refresh),
            ),
          ],
        ),
        if (!widget.result.requireValue.configured)
          const Text('트레이너가 아직 근무 시간을 등록하지 않았습니다. 담당 트레이너에게 문의해 주세요.')
        else if (hour == null)
          const Text('이 날짜에는 신청 가능한 시간이 없습니다. 다른 날짜를 선택해 주세요.')
        else ...[
          DropdownButtonFormField<int>(
            key: ValueKey(hour),
            isExpanded: true,
            initialValue: hour,
            menuMaxHeight: 320,
            decoration: const InputDecoration(
              labelText: '시작 시간대',
              border: OutlineInputBorder(),
            ),
            items: [
              for (final h in hours)
                DropdownMenuItem(value: h, child: Text('$h시')),
            ],
            onChanged: widget.saving
                ? null
                : (value) {
                    setState(() => _hour = value);
                    widget.onSelect(null);
                  },
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              for (final m in widget.minutes.where((m) => m ~/ 60 == hour))
                ChoiceChip(
                  label: Text(minuteLabel(m)),
                  selected: widget.selected == m,
                  showCheckmark: false,
                  onSelected: widget.saving ? null : (_) => widget.onSelect(m),
                ),
            ],
          ),
          if (widget.selected case final m?)
            Text('수업 시간 ${formatBookingTime(bookingStart(widget.day, m))}')
          else
            const Text('원하는 시작 시각을 선택해 주세요.'),
        ],
      ],
    );
  }
}
