import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/supabase/supabase_client.dart';
import '../../auth/auth_providers.dart';
import '../../trainer/ai_review/ai_review_providers.dart';
import '../../trainer/chat/trainer_chat_providers.dart';
import '../../trainer/contract/contract_providers.dart';
import '../../trainer/member/member_providers.dart';
import '../../trainer/renewal/renewal_alert_providers.dart';
import '../../trainer/session_log/session_providers.dart';
import '../../trainer/home/trainer_today_providers.dart';
import '../../trainer/member_card/member_condition_providers.dart';
import '../../trainer/member_card/member_note_providers.dart';
import '../../trainer/member_card/body_measurement_providers.dart';
import '../../trainer/member_card/class_video_providers.dart';
import '../dashboard/admin_dashboard_providers.dart';
import '../trainers/center_trainer_repository.dart';
import 'handover_repository.dart';

final handoverRepositoryProvider = Provider((ref) {
  final scope = ref.watch(managementScopeProvider);
  if (scope == null || scope.isServiceOperator || scope.centerId == null) {
    throw const HandoverFailure('소속 센터의 관리자만 인수인계할 수 있습니다.');
  }
  return HandoverRepository(
    ref.watch(supabaseClientProvider),
    scope.userId,
    scope.centerId!,
  );
});

final handoverOverviewProvider = FutureProvider.autoDispose(
  (ref) => ref.watch(handoverRepositoryProvider).load(),
);

// 관리자와 트레이너를 겸할 때는 뒤로 돌아간 홈과 일정에도 이전 담당 정보가 남지 않아야 한다.
void refreshAfterHandover(WidgetRef ref, String memberId) {
  ref.invalidate(handoverOverviewProvider);
  ref.invalidate(adminDashboardProvider);
  ref.invalidate(trainerRosterProvider);
  ref.invalidate(trainerTodayViewProvider);
  ref.invalidate(conditionsForMemberProvider(memberId));
  ref.invalidate(notesForMemberProvider(memberId));
  ref.invalidate(measurementsForMemberProvider(memberId));
  ref.invalidate(videosForMemberProvider(memberId));
  ref.invalidate(membersListProvider);
  ref.invalidate(memberByIdProvider(memberId));
  ref.invalidate(contractsForMemberProvider(memberId));
  ref.invalidate(contractStatusForMemberProvider(memberId));
  ref.invalidate(recentSessionsForMemberProvider(memberId));
  ref.invalidate(sessionDetailProvider);
  ref.invalidate(trainerBookingsProvider);
  ref.invalidate(trainerPendingRequestsProvider);
  ref.invalidate(trainerRenewalAlertsProvider);
  ref.invalidate(trainerConversationsProvider);
  ref.invalidate(trainerUnreadTotalProvider);
  ref.invalidate(pendingMessagesProvider);
}
