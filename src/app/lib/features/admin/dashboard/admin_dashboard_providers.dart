/// 관리자 대시보드용 Riverpod provider.
///
/// - [adminDashboardRepositoryProvider] : repository 인스턴스
/// - [adminDashboardProvider]           : 대시보드 데이터(요약/트레이너/만료임박)
///
/// 새로고침은 화면에서 `ref.invalidate(adminDashboardProvider)` 로(당겨서 새로고침).
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/supabase/supabase_client.dart';
import '../../auth/auth_providers.dart';
import 'admin_dashboard_repository.dart';

final adminDashboardRepositoryProvider = Provider<AdminDashboardRepository>((
  ref,
) {
  final client = ref.watch(supabaseClientProvider);
  return AdminDashboardRepository(client);
});

/// 대시보드 데이터. AsyncValue 로 로딩/에러/데이터 분기를 화면이 그대로 받는다.
final adminDashboardProvider = FutureProvider.autoDispose<AdminDashboardData>((
  ref,
) async {
  // 계정과 센터가 바뀌면 이전 화면의 자료를 재사용하지 않는다.
  final scope = ref.watch(managementScopeProvider);
  if (scope?.centerId == null || scope!.isServiceOperator) {
    throw StateError('센터 관리자 권한이 필요합니다.');
  }
  return ref.watch(adminDashboardRepositoryProvider).loadDashboard();
});
