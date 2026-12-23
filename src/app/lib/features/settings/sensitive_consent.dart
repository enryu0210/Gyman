import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/config/app_info.dart';
import '../../core/supabase/supabase_client.dart';
import '../auth/auth_providers.dart';
import 'settings_repository.dart';

/// 동의 행이 없는 옛 계정을 필수 약관에 동의한 것으로 간주하지 않는다.
class SensitiveConsent {
  const SensitiveConsent({
    required this.userId,
    required this.revision,
    this.version,
    this.agreedAt,
    this.withdrawnAt,
  });

  final String userId;
  final int? revision;
  final String? version;
  final DateTime? agreedAt;
  final DateTime? withdrawnAt;

  bool get agreed => version != null && agreedAt != null;
  bool get needsRegistration => revision == null;

  factory SensitiveConsent.fromRow(String userId, Map<String, dynamic>? row) {
    DateTime? date(String key) {
      final value = row?[key] as String?;
      return value == null ? null : DateTime.parse(value).toLocal();
    }

    return SensitiveConsent(
      userId: userId,
      revision: row?['sensitive_revision'] as int?,
      version: row?['sensitive_version'] as String?,
      agreedAt: date('sensitive_agreed_at'),
      withdrawnAt: date('sensitive_withdrawn_at'),
    );
  }
}

class SensitiveConsentRepository {
  SensitiveConsentRepository(this._client);
  final SupabaseClient _client;

  Future<SensitiveConsent> fetch() async {
    final id = _client.auth.currentUser?.id;
    if (id == null) throw const SettingsFailure('다시 로그인해 주세요.');
    final row = await _client
        .from('user_consents')
        .select(
          'sensitive_revision,sensitive_version,sensitive_agreed_at,sensitive_withdrawn_at',
        )
        .eq('user_id', id)
        .maybeSingle();
    return SensitiveConsent.fromRow(id, row);
  }

  Future<void> change(
    SensitiveConsent current, {
    required bool agree,
    bool acceptedRequiredTerms = false,
  }) async {
    if (_client.auth.currentUser?.id != current.userId) {
      throw const SettingsFailure('계정이 변경되었습니다. 다시 확인해 주세요.');
    }
    try {
      if (current.needsRegistration) {
        if (!acceptedRequiredTerms || !agree) {
          throw const SettingsFailure('필수 약관을 확인해 주세요.');
        }
        // 다른 기기에서 가입을 마친 경우 기존 결정을 덮어쓰지 않는다.
        await _client
            .from('user_consents')
            .insert(
              SettingsRepository.consentPayload(
                userId: current.userId,
                sensitiveAgreed: true,
              ),
            );
        return;
      }
      await _client.rpc(
        'set_my_sensitive_consent',
        params: {
          'p_expected_user': current.userId,
          'p_expected_revision': current.revision,
          'p_agree': agree,
          'p_version': agree ? kSensitiveConsentVersion : null,
        },
      );
    } on PostgrestException catch (error) {
      if (error.code == 'PT409' || error.code == '23505') {
        throw const SettingsFailure('동의 상태가 바뀌었습니다. 최신 상태를 확인해 주세요.');
      }
      if (error.code == 'PT400') {
        throw const SettingsFailure('앱을 업데이트한 후 동의 내용을 확인해 주세요.');
      }
      rethrow;
    }
  }
}

final sensitiveConsentRepositoryProvider = Provider(
  (ref) => SensitiveConsentRepository(ref.watch(supabaseClientProvider)),
);

final mySensitiveConsentProvider = FutureProvider.autoDispose((ref) {
  // 계정 전환 시 이전 회원의 동의 시각과 변경 권한이 화면에 남지 않게 한다.
  ref.watch(authStateProvider);
  return ref.watch(sensitiveConsentRepositoryProvider).fetch();
});
