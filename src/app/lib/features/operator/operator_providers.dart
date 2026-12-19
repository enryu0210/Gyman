import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/supabase/supabase_client.dart';
import '../auth/auth_providers.dart';
import 'operator_repository.dart';
import 'center_invitation.dart';

final centerInvitesProvider = FutureProvider.autoDispose
    .family<CenterInvitations, String>(
      (ref, centerId) =>
          ref.watch(operatorRepositoryProvider).invites(centerId),
    );

final operatorRepositoryProvider = Provider<OperatorRepository>((ref) {
  final scope = ref.watch(managementScopeProvider);
  if (scope == null || !scope.isServiceOperator) {
    throw StateError('서비스 운영자 권한이 필요합니다.');
  }
  return OperatorRepository(ref.watch(supabaseClientProvider), scope.userId);
});

final operatorOverviewProvider = FutureProvider.autoDispose<OperatorOverview>(
  (ref) => ref.watch(operatorRepositoryProvider).overview(),
);

// 여러 화면에서 같은 작업을 동시에 제출하는 것을 방지한다.
final operatorBusyProvider = AutoDisposeNotifierProvider<OperatorAction, bool>(
  OperatorAction.new,
);

class OperatorAction extends AutoDisposeNotifier<bool> {
  @override
  bool build() => false;

  Future<void> run(Future<void> Function(OperatorRepository) action) async {
    if (state) return;
    final scope = ref.read(managementScopeProvider);
    if (scope?.isServiceOperator != true) return;
    // 저장 중 뒤로가기를 눌러도 완료 시점에 상위 화면의 데이터와 버튼 상태를 복구한다.
    final hold = ref.keepAlive();
    state = true;
    try {
      await action(ref.read(operatorRepositoryProvider));
    } finally {
      if (ref.read(managementScopeProvider) == scope) {
        ref.invalidate(operatorOverviewProvider);
      }
      state = false;
      hold.close();
    }
  }
}
