/// 운영자 문의함 provider + 처리 액션.
///
/// - [supportInboxRepositoryProvider] : 문의함 repository
/// - [supportInquiriesProvider]       : 접근 가능한 문의 목록(미처리 우선)
/// - [openInquiryCountProvider]       : 미처리 건수(관리자 대시보드 배지)
/// - [markInquiryHandledControllerProvider] : 처리완료 표시 액션
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/supabase/supabase_client.dart';
import '../../auth/auth_providers.dart';
import 'support_inbox_repository.dart';

// 계정 전환 중 이전 사용자에게 판정된 권한으로 탈퇴 기록을 그리지 않는다.
final serviceOperatorProvider = Provider<bool>((ref) {
  final id = ref.watch(authStateProvider).asData?.value?.id;
  final role = ref.watch(currentRoleInfoProvider).asData?.value;
  return id != null &&
      role?.resolvedForUserId == id &&
      role?.isServiceOperator == true;
});

final supportInboxRepositoryProvider = Provider<SupportInboxRepository>((ref) {
  // 같은 브라우저에서 관리자를 교체하면 이전 센터의 캐시도 폐기한다.
  ref.watch(authStateProvider.select((user) => user.valueOrNull?.id));
  return SupportInboxRepository(ref.watch(supabaseClientProvider));
});

/// 접근 가능한 문의 목록. 문의함 화면에서 watch.
final supportInquiriesProvider =
    FutureProvider.autoDispose<List<SupportInquiry>>((ref) async {
      return ref.watch(supportInboxRepositoryProvider).fetchAll();
    });

/// 미처리 문의 건수 — 관리자 대시보드의 "문의함" 배지용.
///
/// open 상태 id 만 가볍게 조회(본문 미로드). 센터 관리자는 본인 센터, 서비스 운영자는 전체를 집계한다.
final openInquiryCountProvider = FutureProvider.autoDispose<int>((ref) async {
  ref.watch(authStateProvider.select((user) => user.valueOrNull?.id));
  final rows = await ref
      .watch(supabaseClientProvider)
      .from('support_inquiries')
      .select('id')
      .eq('status', 'open');
  return (rows as List).length;
});

/// 문의 처리완료 표시 컨트롤러. 성공 시 목록·배지 invalidate.
class MarkInquiryHandledController extends AutoDisposeAsyncNotifier<void> {
  @override
  Future<void> build() async {}

  Future<void> markHandled(String id) async {
    state = const AsyncLoading();
    state = await AsyncValue.guard(() async {
      await ref.read(supportInboxRepositoryProvider).markHandled(id);
    });
    if (!state.hasError) {
      ref.invalidate(supportInquiriesProvider);
      ref.invalidate(openInquiryCountProvider);
    }
  }
}

final markInquiryHandledControllerProvider =
    AutoDisposeAsyncNotifierProvider<MarkInquiryHandledController, void>(
      MarkInquiryHandledController.new,
    );
