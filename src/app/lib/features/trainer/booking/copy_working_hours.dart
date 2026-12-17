import 'package:flutter/material.dart';

import '../../../domain/booking_hours.dart';

/// 이미 근무 중인 요일도 덮어쓰므로 복사할 요일을 직접 고르게 한다.
Future<Set<int>?> selectWorkingDays(
  BuildContext context, {
  required int source,
  required List<String> days,
  required WorkingHours hours,
}) {
  final targets = <int>{};
  return showDialog<Set<int>>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, setState) => AlertDialog(
        scrollable: true,
        title: Text('${days[source]} 근무 시간 복사'),
        content: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '선택한 요일의 근무 시간을 ${minuteLabel(hours.start)} – ${minuteLabel(hours.end)}로 변경합니다.',
            ),
            // 기존 휴게 시간도 덮어쓰므로 복사 전에 적용할 값을 명시한다.
            Text(
              hours.rest == null
                  ? '휴게 시간도 없음으로 바뀝니다.'
                  : '휴게 시간 ${hours.rest!.label}도 복사합니다.',
            ),
            for (final (index, day) in days.indexed)
              if (index != source)
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(day),
                  value: targets.contains(index),
                  onChanged: (checked) => setState(() {
                    if (checked == true) {
                      targets.add(index);
                    } else {
                      targets.remove(index);
                    }
                  }),
                ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('취소'),
          ),
          FilledButton(
            onPressed: targets.isEmpty
                ? null
                : () => Navigator.pop(context, targets),
            child: const Text('복사'),
          ),
        ],
      ),
    ),
  );
}
