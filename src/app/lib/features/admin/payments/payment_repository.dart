import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/supabase/supabase_client.dart';
import '../../../core/util/clock_providers.dart';
import '../../auth/auth_providers.dart';
import 'member_payment.dart';
import 'payment_contact.dart';

final paymentRepositoryProvider = Provider((ref) {
  final scope = ref.watch(managementScopeProvider);
  if (scope == null || scope.isServiceOperator || scope.centerId == null) {
    throw StateError('센터 관리자 권한이 필요합니다.');
  }
  return PaymentRepository(ref.watch(supabaseClientProvider), scope);
});

final paymentBookProvider = FutureProvider.autoDispose
    .family<PaymentBook, String?>((ref, member) {
      // 자정을 넘긴 화면도 연체 분류를 갱신한다. 실제 기준일은 서버의 한국 날짜다.
      ref.watch(
        nowProvider.select((now) {
          final day = now.toUtc().add(const Duration(hours: 9));
          return (day.year, day.month, day.day);
        }),
      );
      return ref.watch(paymentRepositoryProvider).load(member);
    });

class PaymentRepository {
  const PaymentRepository(this._client, this._scope);
  final SupabaseClient _client;
  final ManagementScope _scope;

  String get _center {
    if (_client.auth.currentUser?.id != _scope.userId) {
      throw StateError('로그인 계정이 변경되었습니다.');
    }
    return _scope.centerId!;
  }

  Future<PaymentBook> load(String? member) async {
    final response = await _client.rpc(
      'member_recovery_book',
      params: {'p_center_id': _center, 'p_member_id': member},
    );
    return PaymentBook.fromJson(response);
  }

  Future<void> saveContact(
    PaymentContract contract,
    ContactChange change,
  ) async {
    await _client.rpc(
      'manage_receivable_contact',
      params: {
        'p_center_id': _center,
        'p_contract_id': contract.id,
        'p_revision': contract.revision,
        ...change.params,
      },
    );
  }

  Future<void> save(PaymentContract contract, PaymentChange change) async {
    await _client.rpc(
      'manage_member_payment',
      params: {
        'p_center_id': _center,
        'p_contract_id': contract.id,
        'p_revision': contract.revision,
        ...change.params,
      },
    );
  }
}
