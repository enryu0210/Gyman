/// 로그인한 관리자와 담당 센터가 바뀌면 이전 계정의 문의와 배지를 함께 폐기한다.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/supabase/supabase_client.dart';
import '../../auth/auth_providers.dart';
import '../../operator/operator_providers.dart';
import 'support_inbox_repository.dart';

final supportScopeProvider = managementScopeProvider;

// 전체 목록의 행 수 제한에 걸린 오래된 미배정 문의도 서버에서 바로 찾는다.
final unassignedOnlyProvider = StateProvider.autoDispose<bool>((ref) {
  ref.watch(supportScopeProvider);
  return false;
});

final supportInboxRepositoryProvider = Provider<SupportInboxRepository?>((ref) {
  final scope = ref.watch(supportScopeProvider);
  if (scope == null) return null;
  return SupportInboxRepository(ref.watch(supabaseClientProvider), scope);
});

final supportInquiriesProvider =
    FutureProvider.autoDispose<List<SupportInquiry>>((ref) async {
      final repository = ref.watch(supportInboxRepositoryProvider);
      if (repository == null) return const [];
      final unassigned =
          ref.watch(supportScopeProvider)?.isServiceOperator == true &&
          ref.watch(unassignedOnlyProvider);
      return repository.fetchAll(unassignedOnly: unassigned);
    });

final openInquiryCountProvider = FutureProvider.autoDispose<int>((ref) async {
  final repository = ref.watch(supportInboxRepositoryProvider);
  if (repository == null) return 0;
  return repository.countOpen();
});

/// 다른 담당자가 먼저 처리한 경우에도 최신 목록과 배지를 다시 확인한다.
class MarkInquiryHandledController extends AutoDisposeAsyncNotifier<void> {
  @override
  Future<void> build() async {}

  Future<void> markHandled(String id, SupportScope scope) async {
    if (state.isLoading || scope != ref.read(supportScopeProvider)) return;
    final repository = ref.read(supportInboxRepositoryProvider);
    if (repository == null) return;
    final hold = ref.keepAlive();
    state = const AsyncLoading();
    try {
      final result = await AsyncValue.guard(() => repository.markHandled(id));
      if (scope == ref.read(supportScopeProvider)) {
        state = result;
        ref.invalidate(supportInquiriesProvider);
        ref.invalidate(openInquiryCountProvider);
        if (scope.isServiceOperator) ref.invalidate(operatorOverviewProvider);
      } else {
        state = const AsyncData(null);
      }
    } finally {
      hold.close();
    }
  }
}

final markInquiryHandledControllerProvider =
    AutoDisposeAsyncNotifierProvider<MarkInquiryHandledController, void>(
      MarkInquiryHandledController.new,
    );
