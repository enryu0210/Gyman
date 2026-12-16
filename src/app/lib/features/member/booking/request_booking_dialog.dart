/// 회원이 희망 시간을 신청하면 트레이너의 승인 후에만 예약이 확정된다.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/util/clock_providers.dart';
import '../../../core/util/date_format_ko.dart';
import '../../../core/theme/app_theme.dart';
import '../../booking/booking_time.dart';
import '../../booking/booking_week.dart';
import '../../../core/widgets/async_state_views.dart';
import '../../../domain/booking_hours.dart';
import '../../booking/booking_error.dart';
import 'available_times.dart';
import 'member_booking_providers.dart';
import 'member_booking_repository.dart';

// 셸의 하단 탭과 신청 버튼이 경쟁하지 않도록 전체 화면으로 연다.
Future<bool?> showRequestBookingDialog(BuildContext context) =>
    Navigator.of(context, rootNavigator: true).push<bool>(
      MaterialPageRoute(
        builder: (_) => const RequestBookingScreen(),
        fullscreenDialog: true,
      ),
    );

class RequestBookingScreen extends ConsumerStatefulWidget {
  const RequestBookingScreen({super.key});

  @override
  ConsumerState<RequestBookingScreen> createState() =>
      _RequestBookingScreenState();
}

class _RequestBookingScreenState extends ConsumerState<RequestBookingScreen> {
  String? _contractId;
  Object? _error;
  // 시간은 회원이 직접 선택한다. 첫 후보를 실수로 신청하는 상황을 피한다.
  late DateTime _day = DateUtils.addDaysToDate(ref.read(nowProvider), 1);
  int? _selectedMinute;
  final _memoCtrl = TextEditingController();

  @override
  void dispose() {
    _memoCtrl.dispose();
    super.dispose();
  }

  void _clearTime() {
    _selectedMinute = null;
    _error = null;
  }

  void _refresh(BookingDay key) {
    setState(_clearTime);
    ref.invalidate(bookingAvailabilityProvider(key));
  }

  void _selectDay(DateTime day) {
    if (DateUtils.isSameDay(day, _day)) return;
    setState(() {
      _day = day;
      _clearTime();
    });
  }

  /// 잔여 0인 계약이면 한 번 더 확인. true = 진행.
  Future<bool> _confirmIfExhausted(List<BookableContract> contracts) async {
    final c = contracts.firstWhere(
      (c) => c.contractId == _contractId,
      orElse: () => contracts.first,
    );
    if (!c.isExhausted) return true;

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('잔여 횟수 부족'),
        content: const Text(
          '선택한 계약의 잔여 횟수가 0회입니다.\n'
          '그래도 예약을 신청하시겠습니까?\n'
          '(트레이너가 계약을 확인 후 처리합니다.)',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('취소'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('신청'),
          ),
        ],
      ),
    );
    return ok == true;
  }

  Future<void> _submit(
    List<BookableContract> contracts,
    BookingDay key,
    int minute,
  ) async {
    if (ref.read(memberBookingControllerProvider).isLoading) return;
    if (!await _confirmIfExhausted(contracts)) return;
    if (!mounted || ref.read(memberBookingControllerProvider).isLoading) return;
    final scheduledAt = bookingStart(key.day, minute);
    if (!scheduledAt.isAfter(DateTime.now())) {
      _refresh(key);
      return;
    }

    setState(() => _error = null);
    final memo = _memoCtrl.text.trim();
    await ref
        .read(memberBookingControllerProvider.notifier)
        .request(
          contractId: key.contractId,
          scheduledAt: scheduledAt,
          memo: memo.isEmpty ? null : memo,
        );

    if (!mounted) return;
    final state = ref.read(memberBookingControllerProvider);
    if (state.hasError) {
      // 다른 기기에서 먼저 신청한 경우 메모는 남기고 시간만 다시 고르게 한다.
      if (needsBookingRefresh(state.error)) _refresh(key);
      setState(() => _error = state.error);
      return;
    }
    Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final contractsAsync = ref.watch(memberBookableContractsProvider);
    final saving = ref.watch(memberBookingControllerProvider).isLoading;
    final now = ref.watch(nowProvider);
    final today = DateUtils.dateOnly(now);
    // 밤새 화면을 열어 뒀다면 지난 날짜의 시간은 다시 선택해야 한다.
    if (_day.isBefore(today)) {
      _day = today;
      _clearTime();
    }
    String? interval;
    VoidCallback? submit;

    Widget body;
    if (contractsAsync.isLoading) {
      body = const SizedBox(
        height: 120,
        child: Center(child: CircularProgressIndicator()),
      );
    } else if (contractsAsync.hasError) {
      body = AppInlineError(
        message: '계약 정보를 불러오지 못했습니다.',
        onRetry: () => ref.invalidate(memberBookableContractsProvider),
      );
    } else {
      final contracts = contractsAsync.value ?? const <BookableContract>[];
      if (contracts.isEmpty) {
        body = const Text('등록된 PT 계약이 없습니다.\n담당 트레이너에게 계약 등록을 요청해 주세요.');
      } else {
        if (!contracts.any((c) => c.contractId == _contractId)) {
          _contractId = contracts.length == 1
              ? contracts.single.contractId
              : null;
          _clearTime();
        }
        final key = _contractId == null
            ? null
            : (contractId: _contractId!, day: _day);
        final result = key == null
            ? null
            : ref.watch(bookingAvailabilityProvider(key));
        // 새로고침 중 이전 응답이 남아 있어도 저장 버튼을 활성화하지 않는다.
        final minutes = result == null || result.isLoading || result.hasError
            ? const <int>[]
            : result.requireValue.upcoming(_day, now);
        final selected = minutes.contains(_selectedMinute)
            ? _selectedMinute
            : null;
        if (selected != null) {
          interval = formatBookingTime(bookingStart(_day, selected));
        }
        if (!saving && key != null && selected != null) {
          submit = () => _submit(contracts, key, selected);
        }
        body = Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            DropdownButtonFormField<String>(
              initialValue: _contractId,
              isExpanded: true,
              decoration: const InputDecoration(
                border: OutlineInputBorder(),
                labelText: '계약 *',
              ),
              onChanged: saving
                  ? null
                  : (v) => setState(() {
                      _contractId = v;
                      _clearTime();
                    }),
              items: [
                for (final c in contracts)
                  DropdownMenuItem(
                    value: c.contractId,
                    child: Text(
                      _contractLabel(c),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            BookingWeek(
              selected: _day,
              today: today,
              first: today,
              last: DateUtils.addDaysToDate(today, 365),
              enabled: !saving,
              onSelect: _selectDay,
            ),
            const SizedBox(height: 16),
            const Divider(),
            const SizedBox(height: 8),
            if (key != null && result != null)
              AvailableTimes(
                key: ValueKey(key),
                result: result,
                minutes: minutes,
                selected: selected,
                saving: saving,
                onRefresh: () => _refresh(key),
                onSelect: (minute) => setState(() {
                  _selectedMinute = minute;
                  _error = null;
                }),
              )
            else
              const Text('계약을 선택하면 신청 가능한 시간을 확인할 수 있습니다.'),
            const SizedBox(height: 16),
            TextField(
              controller: _memoCtrl,
              enabled: !saving,
              minLines: 1,
              maxLines: 2,
              decoration: const InputDecoration(
                border: OutlineInputBorder(),
                labelText: '메모',
                hintText: '예: 가능하면 오전이 좋아요 (선택)',
              ),
            ),
            const SizedBox(height: 8),
            Text(
              '신청 즉시 시간을 확보하며 횟수는 차감되지 않습니다.\n'
              '트레이너가 승인하면 예약이 확정됩니다.',
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        );
      }
    }

    return PopScope(
      canPop: !saving,
      child: Scaffold(
        appBar: AppBar(title: const Text('예약 신청')),
        body: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 600),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(
                    child: SingleChildScrollView(
                      keyboardDismissBehavior:
                          ScrollViewKeyboardDismissBehavior.onDrag,
                      padding: const EdgeInsets.fromLTRB(16, 16, 16, 28),
                      child: body,
                    ),
                  ),
                  if (contractsAsync.valueOrNull?.isNotEmpty == true)
                    _RequestFooter(
                      day: _day,
                      interval: interval,
                      error: _error,
                      saving: saving,
                      submit: submit,
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  static String _contractLabel(BookableContract c) {
    final remaining = c.isExhausted ? '소진' : '잔여 ${c.remainingSessions}회';
    return '${c.totalSessions}회 PT · $remaining';
  }
}

class _RequestFooter extends StatelessWidget {
  const _RequestFooter({
    required this.day,
    required this.interval,
    required this.error,
    required this.saving,
    required this.submit,
  });
  final DateTime day;
  final String? interval;
  final Object? error;
  final bool saving;
  final VoidCallback? submit;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    // 키보드나 큰 글자가 있어도 메모와 오류 메시지를 모두 읽을 수 있게 한다.
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * .34,
      ),
      child: Material(
        color: theme.colorScheme.surface,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (error case final failure?) BookingError(failure),
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 8,
                children: [
                  if (interval == null)
                    const Text('시작 시간을 선택해 주세요')
                  else
                    Text(
                      interval!,
                      style: theme.textTheme.titleLarge?.merge(
                        AppTheme.figures,
                      ),
                    ),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      if (interval != null)
                        Text(
                          formatKoreanDateHeader(day),
                          style: theme.textTheme.labelLarge,
                        ),
                      Text(
                        '신청 후 승인 대기',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 10),
              FilledButton(
                style: AppTheme.voltButtonStyle,
                onPressed: submit,
                child: Text(saving ? '신청 중' : '신청'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
