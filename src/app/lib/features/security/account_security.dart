import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/supabase/supabase_client.dart';
import '../auth/auth_providers.dart';

enum AccessStep { ready, enroll, challenge, revoked }

typedef LoginDevice = ({
  String id,
  String title,
  bool current,
  bool verified,
  DateTime started,
  DateTime recent,
});

typedef SecurityNotice = ({
  String id,
  String kind,
  bool own,
  bool reviewed,
  String? reference,
  DateTime created,
  int quantity,
});

// 인증 키를 기기 목록, 상태 캐시 또는 오류 메시지에 넣지 않는다.
class SecurityRepository {
  SecurityRepository(this.client);
  final SupabaseClient client;

  Future<AccessStep> status() async {
    try {
      final value = await client.rpc('account_security_status');
      return switch (value) {
        'ready' => AccessStep.ready,
        'enroll' => AccessStep.enroll,
        'challenge' => AccessStep.challenge,
        _ => throw StateError('인증 상태를 확인할 수 없습니다.'),
      };
    } on PostgrestException catch (error) {
      if (error.code == 'PT401') return AccessStep.revoked;
      rethrow;
    }
  }

  Future<AuthMFAEnrollResponse> startEnrollment() async {
    final api = client.auth.mfa;
    // 이 SDK의 listFactors는 세션을 갱신해 등록 중인 화면을 닫을 수 있다.
    // 현재 사용자의 등록 정보를 서버에서 읽되 세션은 바꾸지 않는다.
    final factors = (await client.auth.getUser()).user?.factors ?? [];
    if (factors.any(
      (f) =>
          f.factorType == FactorType.totp && f.status == FactorStatus.verified,
    )) {
      throw StateError('이미 등록된 인증 앱이 있습니다.');
    }
    // 이전 등록 화면을 닫고 다시 시작한 경우 미완료 상태의 전용 항목만 정리한다.
    for (final factor in factors) {
      if (factor.friendlyName == 'Gyman' &&
          factor.factorType == FactorType.totp &&
          factor.status == FactorStatus.unverified) {
        await api.unenroll(factor.id);
      }
    }
    return api.enroll(
      factorType: FactorType.totp,
      issuer: 'Gyman',
      friendlyName: 'Gyman',
    );
  }

  Future<void> verify(String code, {String? enrollmentId}) async {
    if (!RegExp(r'^\d{6}$').hasMatch(code)) {
      throw const FormatException('인증 번호를 확인해 주세요.');
    }
    final api = client.auth.mfa;
    final factorId =
        enrollmentId ??
        (await client.auth.getUser()).user?.factors
            ?.firstWhere(
              (f) =>
                  f.factorType == FactorType.totp &&
                  f.status == FactorStatus.verified,
            )
            .id;
    if (factorId == null) throw StateError('인증 앱 등록 상태를 확인해 주세요.');
    await api.challengeAndVerify(factorId: factorId, code: code);
    // 현재 SDK는 인증 앱 확인 이벤트에서 실시간 채널을 자동 갱신하지 않는다.
    // 기존 로그인 수준으로 채팅 구독이 묶이지 않도록 갱신된 세션을 전달한다.
    await client.realtime.setAuth(client.auth.currentSession?.accessToken);
    if (await status() != AccessStep.ready) {
      throw StateError('인증 상태 갱신이 필요합니다.');
    }
  }

  Future<List<LoginDevice>> devices() async {
    final rows = await client.rpc('my_login_devices') as List;
    return [
      for (final row in rows)
        (
          id: row['id'] as String,
          title: row['device'] as String,
          current: row['current'] == true,
          verified: row['verified'] == true,
          started: DateTime.parse(row['started'] as String).toLocal(),
          recent: DateTime.parse(row['recent'] as String).toLocal(),
        ),
    ];
  }

  Future<bool> endSession(String id) async =>
      await client.rpc('end_other_login', params: {'p_session': id}) == true;

  Future<List<SecurityNotice>> alerts() async {
    final rows = await client.rpc('security_alert_inbox') as List;
    return [
      for (final row in rows)
        (
          id: row['id'] as String,
          kind: row['kind'] as String,
          own: row['own'] == true,
          reviewed: row['reviewed'] == true,
          reference: row['reference'] as String?,
          created: DateTime.parse(row['created'] as String).toLocal(),
          quantity: row['quantity'] as int,
        ),
    ];
  }

  Future<void> markReviewed(String id) async {
    await client.rpc('review_security_alert', params: {'p_alert': id});
  }
}

final securityRepositoryProvider = Provider(
  (ref) => SecurityRepository(ref.watch(supabaseClientProvider)),
);
typedef AccountCheck = ({String userId, AccessStep step});

final accountCheckProvider = FutureProvider<AccountCheck?>((ref) async {
  final id = ref.watch(authStateProvider).asData?.value?.id;
  if (id == null || !ref.watch(isSupabaseReadyProvider)) return null;
  final repository = ref.watch(securityRepositoryProvider);
  var disposed = false;
  var checking = false;
  Timer? timer;
  ref.onDispose(() {
    disposed = true;
    timer?.cancel();
  });
  final step = await repository.status();
  // 다른 기기에서 로그아웃했을 때 지금 열린 화면도 정리한다. 변경이 없을 때는 작성 중인 폼을 보존한다.
  if (!disposed && step == AccessStep.ready) {
    timer = Timer.periodic(const Duration(minutes: 1), (_) async {
      if (disposed || checking) return;
      checking = true;
      try {
        final latest = await repository.status();
        if (!disposed && latest != step) ref.invalidateSelf();
      } catch (_) {
        if (!disposed) ref.invalidateSelf();
      } finally {
        checking = false;
      }
    });
  }
  return (userId: id, step: step);
});

final deviceListProvider = FutureProvider.autoDispose<List<LoginDevice>>((
  ref,
) async {
  final check = ref.watch(accountCheckProvider).asData?.value;
  if (check?.step != AccessStep.ready) return [];
  return ref.watch(securityRepositoryProvider).devices();
});

final securityNoticesProvider =
    FutureProvider.autoDispose<List<SecurityNotice>>((ref) async {
      final check = ref.watch(accountCheckProvider).asData?.value;
      if (check?.step != AccessStep.ready) return [];
      final timer = Timer(const Duration(minutes: 1), ref.invalidateSelf);
      ref.onDispose(timer.cancel);
      return ref.watch(securityRepositoryProvider).alerts();
    });
