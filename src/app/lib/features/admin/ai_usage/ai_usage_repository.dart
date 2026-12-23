import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/supabase/supabase_client.dart';
import '../../../core/util/date_format_ko.dart';
import '../../auth/auth_providers.dart';
import 'ai_usage.dart';

final aiUsageRepositoryProvider = Provider((ref) {
  final scope = ref.watch(managementScopeProvider);
  if (scope == null || scope.isServiceOperator || scope.centerId == null) {
    throw StateError('센터 관리자 권한이 필요합니다.');
  }
  return AiUsageRepository(ref.watch(supabaseClientProvider), scope);
});

// 시작일을 고르기 전에는 서버의 한국 날짜를 기준으로 최근 7일을 조회한다.
final centerAiUsageProvider = FutureProvider.autoDispose
    .family<CenterAiUsage, DateTime?>(
      (ref, start) => ref.watch(aiUsageRepositoryProvider).load(start),
    );

class AiUsageRepository {
  const AiUsageRepository(this._client, this._scope);
  final SupabaseClient _client;
  final ManagementScope _scope;

  Future<CenterAiUsage> load(DateTime? start) async {
    if (_client.auth.currentUser?.id != _scope.userId) {
      throw StateError('로그인 계정이 변경되었습니다.');
    }
    final data =
        await _client.rpc(
              'center_ai_usage',
              params: {if (start != null) 'p_start': formatKoreanDate(start)},
            )
            as Map<String, dynamic>;
    // 조회 도중 소속이나 로그인 계정이 바뀌면 이전 센터의 응답을 버린다.
    if (_client.auth.currentUser?.id != _scope.userId ||
        data['center_id'] != _scope.centerId) {
      throw StateError('센터 권한이 변경되었습니다.');
    }
    return CenterAiUsage.fromJson(data);
  }
}
