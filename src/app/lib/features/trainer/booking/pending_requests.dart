import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:phosphor_icons/phosphor_icons.dart';

import '../../../core/widgets/async_state_views.dart';
import '../../booking/booking_time.dart';
import '../../../domain/today_schedule.dart';
import '../home/today_state_chip.dart';
import '../session_log/session_providers.dart';
import '../session_log/session_repository.dart';
import 'request_action_sheet.dart';

/// 다른 주에 들어온 요청도 빠짐없이 확인하되 선택일 목록에는 같은 행을 반복하지 않는다.
class PendingRequests extends ConsumerWidget {
  const PendingRequests({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final style = todayStateStyle(
      TodaySessionState.pending,
      Theme.of(context).colorScheme,
    );
    return ref
        .watch(trainerPendingRequestsProvider)
        .when(
          loading: () => const LinearProgressIndicator(),
          error: (_, _) => AppInlineError(
            message: '승인 대기를 불러오지 못했습니다.',
            onRetry: () => ref.invalidate(trainerPendingRequestsProvider),
          ),
          data: (requests) {
            if (requests.isEmpty) return const SizedBox.shrink();
            return Material(
              color: style.bg,
              borderRadius: BorderRadius.circular(14),
              child: ListTile(
                leading: Icon(
                  PhosphorIconsRegular.calendarCheck,
                  color: style.fg,
                ),
                title: Text(
                  '전체 승인 대기 ${requests.length}건',
                  style: TextStyle(color: style.fg),
                ),
                trailing: Icon(Icons.chevron_right, color: style.fg),
                onTap: () => showPendingRequests(context),
              ),
            );
          },
        );
  }
}

Future<void> showPendingRequests(BuildContext context) async {
  final row = await showModalBottomSheet<TrainerBookingRow>(
    context: context,
    showDragHandle: true,
    useSafeArea: true,
    builder: (context) => Consumer(
      builder: (context, ref, _) {
        final requests = ref.watch(trainerPendingRequestsProvider);
        return requests.when(
          loading: () => const AppLoadingView(),
          error: (_, _) => AppErrorView(
            message: '승인 대기를 불러오지 못했습니다.',
            onRetry: () => ref.invalidate(trainerPendingRequestsProvider),
          ),
          data: (rows) => SafeArea(
            child: ListView(
              shrinkWrap: true,
              children: [
                ListTile(
                  title: Text(
                    '전체 승인 대기 ${rows.length}건',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                ),
                for (final row in rows)
                  ListTile(
                    title: Text(row.memberName),
                    subtitle: Text(
                      formatBookingDateTime(row.session.scheduledAt),
                    ),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => Navigator.of(context).pop(row),
                  ),
              ],
            ),
          ),
        );
      },
    ),
  );
  if (row == null || !context.mounted) return;
  await showRequestActionSheet(
    context,
    session: row.session,
    memberId: row.memberId,
    memberName: row.memberName,
  );
}
