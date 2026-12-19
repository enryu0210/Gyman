import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/supabase/supabase_client.dart';
import '../../../core/util/date_format_ko.dart';
import '../../auth/auth_providers.dart';
import 'settlement.dart';

final settlementRepositoryProvider = Provider((ref) {
  final scope = ref.watch(managementScopeProvider);
  if (scope == null || scope.centerId == null || scope.isServiceOperator) {
    throw StateError('센터 관리자 권한이 필요합니다.');
  }
  return SettlementRepository(
    ref.watch(supabaseClientProvider),
    scope.userId,
    scope.centerId!,
  );
});

final settlementProvider = FutureProvider.autoDispose
    .family<Settlement, DateTime>(
      (ref, month) => ref.watch(settlementRepositoryProvider).read(month),
    );

class SettlementRepository {
  SettlementRepository(this._client, this._user, this._center);
  final SupabaseClient _client;
  final String _user;
  final String _center;

  // 계정 전환과 중복 확정을 구별하기 위해 모든 쓰기에 조회 당시 버전을 포함한다.
  Future<dynamic> _call(
    String name,
    DateTime month, {
    String? revision,
    Map<String, dynamic> params = const {},
  }) async {
    if (_client.auth.currentUser?.id != _user) {
      throw StateError('로그인 계정이 변경됐습니다.');
    }
    return _client.rpc(
      name,
      params: {
        'p_center_id': _center,
        'p_month': formatKoreanDate(month),
        'p_revision': ?revision,
        ...params,
      },
    );
  }

  Future<Settlement> read(DateTime month) async =>
      Settlement.fromJson(month, await _call('center_settlement', month));

  Future<void> setRates(Settlement report, String id, Rates rates) async {
    await _call(
      'set_trainer_rates',
      report.month,
      revision: report.revision,
      params: {'p_trainer_id': id, 'p_bps': rates.bps, 'p_fee': rates.fee},
    );
  }

  Future<void> correct(
    Settlement report,
    SettlementItem item,
    Correction change,
  ) async {
    await _call(
      'correct_settlement_item',
      report.month,
      revision: report.revision,
      params: {
        'p_kind': item.kind,
        'p_id': item.id,
        'p_trainer_id': change.trainerId,
        'p_price': change.price,
      },
    );
  }

  Future<void> setClosed(Settlement report, bool closed) async {
    await _call(
      'set_settlement_closed',
      report.month,
      revision: report.revision,
      params: {'p_closed': closed},
    );
  }
}
