import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/util/date_format_ko.dart';
import '../../../core/widgets/session_status_badge.dart';
import '../../../domain/models/enums.dart';
import '../../../domain/today_schedule.dart';
import '../../booking/booking_time.dart';
import '../home/today_state_chip.dart';
import '../home/trainer_today_providers.dart';
import '../session_log/booking_status_sheet.dart';
import 'request_action_sheet.dart';

class BookingTimeline extends StatelessWidget {
  const BookingTimeline({super.key, required this.items});
  final List<TrainerTodayItem> items;

  @override
  Widget build(BuildContext context) {
    final rows = <Widget>[];
    DateTime? previousEnd;
    for (final item in items) {
      // 취소는 이력으로만 남긴다. 공백은 근무표나 회원 계약을 확인한 예약 가능 시간이 아니다.
      if (item.state != TodaySessionState.canceled) {
        final start = item.scheduledAt;
        final gap = previousEnd == null
            ? 0
            : start.difference(previousEnd).inMinutes;
        if (gap > 0) rows.add(_Interval(minutes: gap));
        previousEnd = start.add(kDefaultSessionDuration);
      }
      rows.add(_SessionRow(item: item));
    }
    return Card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: rows,
      ),
    );
  }
}

class _Interval extends StatelessWidget {
  const _Interval({required this.minutes});
  final int minutes;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      color: theme.colorScheme.surfaceContainer,
      padding: EdgeInsets.symmetric(
        horizontal: 16,
        vertical: (minutes / 8).clamp(5.0, 12.0),
      ),
      child: Row(
        children: [
          Icon(
            Icons.more_time_outlined,
            color: theme.colorScheme.onSurfaceVariant,
            size: 16,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              '수업 사이 $minutes분',
              style: theme.textTheme.bodySmall?.copyWith(
                fontWeight: FontWeight.w600,
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SessionRow extends StatelessWidget {
  const _SessionRow({required this.item});
  final TrainerTodayItem item;

  void _open(BuildContext context) {
    final session = item.row.session;
    if (session.status == SessionStatus.requested) {
      showRequestActionSheet(
        context,
        session: session,
        memberId: item.memberId,
        memberName: item.memberName,
      );
    } else {
      showBookingStatusSheet(
        context,
        session: session,
        memberId: item.memberId,
        memberName: item.memberName,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final status = item.row.session.status;
    final end = formatBookingEnd(item.scheduledAt);
    return InkWell(
      onTap: () => _open(context),
      onLongPress: () => context.push('/trainer/members/${item.memberId}'),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  formatHm(item.scheduledAt),
                  style: theme.textTheme.titleMedium?.merge(AppTheme.figures),
                ),
                const SizedBox(height: 4),
                Text(
                  end.replaceFirst('다음 날 ', '다음 날\n'),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ],
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: double.infinity,
                    child: Wrap(
                      alignment: WrapAlignment.spaceBetween,
                      spacing: 8,
                      runSpacing: 6,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          item.memberName,
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        // 지각 취소는 차감 정책에 영향을 주므로 일반 취소와 구분한다.
                        if (status == SessionStatus.lateCancel)
                          SessionStatusBadge(status: status)
                        else
                          TodayStateChip(state: item.state),
                      ],
                    ),
                  ),
                  if (item.memo case final memo?)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(
                        memo,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(width: 6),
            Icon(Icons.chevron_right, color: colors.onSurfaceVariant, size: 18),
          ],
        ),
      ),
    );
  }
}
