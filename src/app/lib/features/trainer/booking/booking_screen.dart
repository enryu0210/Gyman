import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/util/clock_providers.dart';
import '../../../core/util/date_format_ko.dart';
import '../../../core/widgets/async_state_views.dart';
import '../../booking/booking_week.dart';
import '../home/trainer_today_providers.dart';
import '../session_log/session_providers.dart';
import 'booking_timeline.dart';
import 'pending_requests.dart';
import 'working_hours_screen.dart';

class BookingScreen extends ConsumerStatefulWidget {
  const BookingScreen({super.key});

  @override
  ConsumerState<BookingScreen> createState() => _BookingScreenState();
}

class _BookingScreenState extends ConsumerState<BookingScreen> {
  // 오늘을 보고 있다면 자정을 넘겨도 자동으로 새 날짜를 따라간다.
  DateTime? _selected;
  bool _wholeWeek = false;

  void _refresh(DateTime monday) {
    ref.invalidate(trainerBookingsProvider(monday));
    ref.invalidate(trainerPendingRequestsProvider);
  }

  @override
  Widget build(BuildContext context) {
    final now = ref.watch(nowProvider);
    final today = DateUtils.dateOnly(now);
    final selected = _selected ?? today;
    final monday = bookingMonday(selected);
    final bookings = ref.watch(trainerBookingsProvider(monday));

    return Scaffold(
      appBar: AppBar(
        title: const Text('수업 일정'),
        actions: [
          TextButton.icon(
            onPressed: () => showWorkingHours(context),
            icon: const Icon(Icons.schedule_outlined, size: 18),
            label: const Text('근무 시간'),
          ),
          IconButton(
            tooltip: '새로고침',
            icon: const Icon(Icons.refresh),
            onPressed: () => _refresh(monday),
          ),
        ],
      ),
      body: SafeArea(
        child: RefreshIndicator(
          onRefresh: () async => _refresh(monday),
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
            children: [
              const PendingRequests(),
              BookingWeek(
                selected: selected,
                today: today,
                first: DateTime(today.year - 1),
                last: DateTime(today.year + 2, 12, 31),
                onSelect: (day) => setState(() {
                  _selected = DateUtils.isSameDay(day, today) ? null : day;
                  _wholeWeek = false;
                }),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      _wholeWeek ? '주간 일정' : formatKoreanDateHeader(selected),
                      style: Theme.of(context).textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                  TextButton.icon(
                    onPressed: () => setState(() => _wholeWeek = !_wholeWeek),
                    icon: Icon(
                      _wholeWeek
                          ? Icons.view_day_outlined
                          : Icons.date_range_outlined,
                      size: 18,
                    ),
                    label: Text(_wholeWeek ? '하루 보기' : '주간 보기'),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              bookings.when(
                loading: () => const AppLoadingView(),
                error: (_, _) => AppInlineError(
                  message: '예약을 불러오지 못했습니다.',
                  onRetry: () => _refresh(monday),
                ),
                data: (rows) {
                  final views = [
                    for (var i = 0; i < (_wholeWeek ? 7 : 1); i++)
                      trainerDayView(
                        rows,
                        _wholeWeek
                            ? DateUtils.addDaysToDate(monday, i)
                            : selected,
                        now,
                      ),
                  ];
                  if (views.every((view) => view.isEmpty)) {
                    return const AppEmptyView(
                      icon: Icons.event_note_outlined,
                      title: '등록된 수업이 없습니다',
                      message: '회원 상세에서 예약을 등록하거나 다른 날짜를 선택해 주세요.',
                    );
                  }
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (final view in views)
                        if (!view.isEmpty) ...[
                          if (_wholeWeek)
                            Padding(
                              padding: const EdgeInsets.symmetric(vertical: 12),
                              child: Text(
                                formatKoreanDateHeader(
                                  view.items.first.scheduledAt,
                                ),
                                style: Theme.of(context).textTheme.titleMedium,
                              ),
                            ),
                          BookingTimeline(items: view.items),
                        ],
                    ],
                  );
                },
              ),
            ],
          ),
        ),
      ),
    );
  }
}
