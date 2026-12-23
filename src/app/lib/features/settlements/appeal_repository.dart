import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/supabase/supabase_client.dart';
import '../../core/util/date_format_ko.dart';
import '../../domain/models/enums.dart';
import '../auth/auth_providers.dart';
import 'statement.dart';

// 계정 전환 직후 이전 역할 판정으로 새 사용자의 정산을 열지 않는다.
final statementOwnerProvider = Provider<String?>((ref) {
  final id = ref.watch(authStateProvider).asData?.value?.id;
  final info = ref.watch(currentRoleInfoProvider).asData?.value;
  if (info == null ||
      info.resolvedForUserId != id ||
      info.role != UserRole.trainer ||
      info.isTrainerPaused ||
      info.isServiceOperator) {
    return null;
  }
  return id;
});

final appealRepositoryProvider = Provider((ref) {
  final id = ref.watch(authStateProvider).asData?.value?.id;
  if (id == null) throw StateError('로그인이 필요합니다.');
  return AppealRepository(ref.watch(supabaseClientProvider), id);
});

final statementHistoryProvider = FutureProvider.autoDispose
    .family<StatementHistory, DateTime?>((ref, month) {
      if (ref.watch(statementOwnerProvider) == null) {
        throw StateError('트레이너 권한이 필요합니다.');
      }
      return ref.watch(appealRepositoryProvider).read(month);
    });

final pendingAppealCountProvider = FutureProvider.autoDispose<int>((ref) {
  final center = ref.watch(managementScopeProvider)?.centerId;
  if (center == null) return 0;
  return ref.watch(appealRepositoryProvider).count(center);
});

final appealInboxProvider = FutureProvider.autoDispose<List<SettlementAppeal>>((
  ref,
) {
  final center = ref.watch(managementScopeProvider)?.centerId;
  if (center == null) throw StateError('센터 관리자 권한이 필요합니다.');
  return ref.watch(appealRepositoryProvider).inbox(center);
});

class AppealRepository {
  AppealRepository(this._client, this._user);
  final SupabaseClient _client;
  final String _user;

  Future<dynamic> _call(String name, Map<String, dynamic> params) async {
    if (_client.auth.currentUser?.id != _user) {
      throw StateError('로그인 계정이 변경됐습니다.');
    }
    return _client.rpc(name, params: params);
  }

  Future<StatementHistory> read(DateTime? month) async =>
      StatementHistory.fromJson(
        await _call('my_settlement', {
          'p_month': month == null ? null : formatKoreanDate(month),
        }),
      );

  Future<void> submit(String closingId, int? index, String reason) async {
    await _call('submit_settlement_appeal', {
      'p_closing_id': closingId,
      'p_item_index': index,
      'p_reason': reason,
    });
  }

  Future<int> count(String center) async =>
      await _call('pending_settlement_appeal_count', {'p_center_id': center})
          as int;

  Future<List<SettlementAppeal>> inbox(String center) async {
    final rows =
        await _call('center_settlement_appeals', {'p_center_id': center})
            as List;
    return [for (final row in rows) SettlementAppeal.fromJson(row)];
  }

  Future<void> answer(String center, String id, String answer) async {
    await _call('answer_settlement_appeal', {
      'p_center_id': center,
      'p_id': id,
      'p_answer': answer,
    });
  }
}
