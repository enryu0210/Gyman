import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/util/date_format_ko.dart';
import '../../../core/widgets/async_state_views.dart';
import '../../../domain/booking_hours.dart';
import 'working_hours_repository.dart';

class DaysOffScreen extends ConsumerStatefulWidget {
  const DaysOffScreen({super.key});

  @override
  ConsumerState<DaysOffScreen> createState() => _DaysOffState();
}

class _DaysOffState extends ConsumerState<DaysOffScreen> {
  bool _busy = false;
  String? _error;

  Future<void> _change(List<DateTime> days, {DateTime? remove}) async {
    if (_busy) return;
    // 달력이 열린 동안 계정이 바뀌면 이전 계정의 편집을 새 계정에 저장하지 않는다.
    final repository = ref.read(workingHoursRepositoryProvider);
    final today = koreaBookingDate(DateTime.now());
    final last = DateTime(today.year, today.month, today.day + 365);
    final blocked = days.map(formatKoreanDate).toSet();
    bool available(DateTime date) => !blocked.contains(formatKoreanDate(date));
    final day =
        remove ??
        await showDatePicker(
          context: context,
          helpText: '휴무일 선택',
          cancelText: '취소',
          confirmText: '휴무일 추가',
          firstDate: today,
          lastDate: last,
          currentDate: today,
          selectableDayPredicate: available,
        );
    if (!mounted || day == null) return;
    if (remove != null) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialog) => AlertDialog(
          scrollable: true,
          title: const Text('휴무를 해제할까요?'),
          content: Text('${formatKoreanDate(day)}에 요일별 근무 시간이 다시 적용됩니다.'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog, false),
              child: const Text('취소'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialog, true),
              child: const Text('해제'),
            ),
          ],
        ),
      );
      if (!mounted || confirmed != true) return;
    }
    if (repository != ref.read(workingHoursRepositoryProvider)) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await repository.setDayOff(day, closed: remove == null);
      if (mounted) ref.invalidate(daysOffProvider);
    } catch (_) {
      if (mounted) setState(() => _error = '휴무일을 변경하지 못했습니다. 다시 시도해 주세요.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final days = ref.watch(daysOffProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('날짜별 휴무')),
      body: SafeArea(
        child: days.when(
          skipLoadingOnRefresh: false,
          loading: () => const AppLoadingView(),
          error: (_, _) => AppErrorView(
            message: '휴무일을 불러오지 못했습니다.',
            onRetry: () => ref.invalidate(daysOffProvider),
          ),
          data: (dates) => ListView(
            padding: const EdgeInsets.all(16),
            children: [
              const Text('특정 날짜만 회원의 새 예약 신청을 막습니다. 기존 신청과 확정 수업은 그대로 유지됩니다.'),
              const SizedBox(height: 16),
              FilledButton.icon(
                onPressed: _busy || dates.length >= 366
                    ? null
                    : () => _change(dates),
                icon: const Icon(Icons.event_busy_outlined),
                label: const Text('휴무일 추가'),
              ),
              const SizedBox(height: 16),
              if (_busy) const LinearProgressIndicator(),
              if (_error != null) AppInlineError(message: _error!),
              if (dates.isEmpty) const Text('예정된 휴무일이 없습니다.'),
              for (final day in dates)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text('${day.year}년 ${formatKoreanDateHeader(day)}'),
                  trailing: TextButton(
                    onPressed: _busy ? null : () => _change(dates, remove: day),
                    child: const Text('휴무 해제'),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
