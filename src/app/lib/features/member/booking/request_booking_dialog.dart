/// 회원 예약 신청 다이얼로그 (회원 로드맵 ⑤).
///
/// 회원이 계약/날짜/시각/메모를 골라 예약을 "신청"한다. 확정이 아니라 신청이며,
/// 트레이너 승인 후에야 확정(scheduled)된다. 신청 시점엔 잔여 횟수가 차감되지 않는다.
///
/// 잔여 0인 계약은 신청 시 한 번 더 확인(트레이너가 새 계약 등 판단할 여지는 남김).
///
/// UI 패턴은 트레이너 측 add_booking_dialog 와 일관되게 유지.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/util/clock_providers.dart';
import '../../../core/util/date_format_ko.dart';
import '../../../core/widgets/async_state_views.dart';
import '../../../domain/booking_hours.dart';
import '../../booking/booking_error.dart';
import 'available_times.dart';
import 'member_booking_providers.dart';
import 'member_booking_repository.dart';

/// 다이얼로그 호출 — 신청 성공 시 true 반환.
Future<bool?> showRequestBookingDialog(BuildContext context) {
  return showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (_) => const _RequestBookingDialog(),
  );
}

class _RequestBookingDialog extends ConsumerStatefulWidget {
  const _RequestBookingDialog();

  @override
  ConsumerState<_RequestBookingDialog> createState() =>
      _RequestBookingDialogState();
}

class _RequestBookingDialogState extends ConsumerState<_RequestBookingDialog> {
  String? _contractId;
  Object? _error;
  // 시간은 회원이 직접 선택한다. 첫 후보를 실수로 신청하는 상황을 피한다.
  DateTime _day = DateUtils.addDaysToDate(DateTime.now(), 1);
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

  Future<void> _pickDate() async {
    final today = DateUtils.dateOnly(DateTime.now());
    final date = await showDatePicker(
      context: context,
      initialDate: _day.isBefore(today) ? today : _day,
      firstDate: today,
      lastDate: DateUtils.addDaysToDate(today, 365),
      helpText: '희망 수업 일자',
    );
    if (date == null || !mounted) return;
    setState(() {
      _clearTime();
      _day = date;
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
            : result.requireValue.upcoming(_day, ref.watch(nowProvider));
        final selected = minutes.contains(_selectedMinute)
            ? _selectedMinute
            : null;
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
            InkWell(
              onTap: saving ? null : _pickDate,
              child: InputDecorator(
                decoration: const InputDecoration(
                  border: OutlineInputBorder(),
                  labelText: '희망 날짜 *',
                  suffixIcon: Icon(Icons.calendar_today_outlined),
                ),
                child: Text('${_day.year}년 ${formatKoreanDateHeader(_day)}'),
              ),
            ),
            if (_error case final error?) BookingError(error),
            if (key != null && result != null)
              AvailableTimes(
                key: ValueKey(key),
                day: _day,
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
            const SizedBox(height: 12),
            TextField(
              controller: _memoCtrl,
              enabled: !saving,
              maxLines: 2,
              decoration: const InputDecoration(
                border: OutlineInputBorder(),
                labelText: '메모',
                hintText: '예: 가능하면 오전이 좋아요 (선택)',
              ),
            ),
            const SizedBox(height: 8),
            Text(
              '승인 대기 중에도 이 시간은 확보됩니다.\n'
              '트레이너가 승인하면 예약이 확정됩니다.\n'
              '신청만으로는 잔여 횟수가 차감되지 않습니다.',
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        );
      }
    }

    return AlertDialog(
      title: const Text('예약 신청'),
      // 휴대폰에서도 계약과 날짜, 시작 시각을 읽기 충분한 폭을 확보한다.
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      content: SizedBox(width: 440, child: SingleChildScrollView(child: body)),
      actions: [
        TextButton(
          onPressed: saving ? null : () => Navigator.of(context).pop(false),
          child: const Text('취소'),
        ),
        FilledButton(
          onPressed: submit,
          child: saving
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Text('신청'),
        ),
      ],
    );
  }

  static String _contractLabel(BookableContract c) {
    final remaining = c.isExhausted ? '소진' : '잔여 ${c.remainingSessions}';
    return '${c.totalSessions}회 PT · $remaining';
  }
}
