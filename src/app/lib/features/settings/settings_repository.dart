/// 설정 화면 데이터 접근 — 문의 전송 / 동의 기록 / 회원 탈퇴.
///
/// **왜 한 repository로 묶나:** 모두 "계정/지원" 성격의 단발 동작이라 화면과
/// co-locate 한다. 탈퇴만 Edge Function(service_role 필요), 나머지는 RLS 직접 접근.
///
/// 참고: migrations 0033(support_inquiries)·0034(user_consents),
///       functions/delete-account, docs/untok_improvement_plan.md §5 A·B.
library;

import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/config/app_info.dart';

/// 설정 동작 실패를 사용자 친화 메시지로 감싼 예외.
class SettingsFailure implements Exception {
  final String message;
  final Object? cause;
  const SettingsFailure(this.message, {this.cause});

  @override
  String toString() => 'SettingsFailure($message)';
}

class SettingsRepository {
  final SupabaseClient _client;

  SettingsRepository(this._client);

  /// 앱 내 문의 전송 — support_inquiries 에 본인 명의로 적재(RLS).
  ///
  /// 센터 및 운영 권한은 DB가 판정한다. [role] 은 작성 시점 역할 라벨(참고용).
  Future<void> submitInquiry({required String message, String? role}) async {
    final uid = _client.auth.currentUser?.id;
    if (uid == null) throw const SettingsFailure('로그인이 필요합니다.');
    final trimmed = message.trim();
    if (trimmed.isEmpty) throw const SettingsFailure('문의 내용을 입력해 주세요.');

    try {
      await _client.from('support_inquiries').insert({
        'user_id': uid,
        'role': role,
        'message': trimmed,
        'app_version': kAppVersion,
      });
    } catch (e) {
      throw SettingsFailure('문의 전송에 실패했습니다. 잠시 후 다시 시도해 주세요.', cause: e);
    }
  }

  /// 가입 시 최초 선택만 저장한다. 이후 철회와 재동의는 본인 설정에서만 처리한다.
  Future<void> recordConsent({bool? sensitiveAgreed}) async {
    final uid = _client.auth.currentUser?.id;
    if (uid == null) throw const SettingsFailure('로그인이 필요합니다.');
    try {
      // 소셜·재시도 경로에서는 기존 선택 및 동의한 버전까지 그대로 유지한다.
      await _client
          .from('user_consents')
          .upsert(
            consentPayload(userId: uid, sensitiveAgreed: sensitiveAgreed),
            ignoreDuplicates: true,
          );
      // 메일 인증 후 연결 화면에서 처음 체크한 경우에만 빠진 선택을 보완한다.
      // 철회·재동의를 한 계정은 변경 번호가 0이 아니므로 재시도가 결정을 되돌리지 못한다.
      if (sensitiveAgreed == true) {
        final initial = await _client
            .from('user_consents')
            .select('sensitive_revision')
            .eq('user_id', uid)
            .eq('sensitive_revision', 0)
            .isFilter('sensitive_version', null)
            .maybeSingle();
        if (initial != null) {
          await _client.rpc('set_my_sensitive_consent', params: {
            'p_expected_user': uid,
            'p_expected_revision': 0,
            'p_agree': true,
            'p_version': kSensitiveConsentVersion,
          });
        }
      }
    } catch (e) {
      throw SettingsFailure('동의를 저장하지 못했습니다. 다시 시도해 주세요.', cause: e);
    }
  }

  /// [recordConsent] 가 보내는 upsert payload.
  ///
  /// 선택하지 않은 경로가 기존 기록을 바꾸지 않는지 단위 테스트와 로컬 웹 통합 테스트에서 확인한다.
  ///
  /// [now] 는 테스트에서 시각을 고정하기 위한 주입점(기본값 = 현재 시각).
  static Map<String, dynamic> consentPayload({
    required String userId,
    bool? sensitiveAgreed,
    DateTime? now,
  }) {
    return {
      'user_id': userId,
      'terms_version': kTermsVersion,
      'privacy_version': kPrivacyVersion,
      if (sensitiveAgreed != null) ...{
        // 동의 안 함이면 NULL — "동의한 적 없음"과 같은 상태로 둔다.
        'sensitive_version': sensitiveAgreed ? kSensitiveConsentVersion : null,
        'sensitive_agreed_at': sensitiveAgreed
            ? (now ?? DateTime.now()).toUtc().toIso8601String()
            : null,
      },
    };
  }

  /// 회원 탈퇴(익명화) — Edge Function `delete-account` 호출.
  ///
  /// 서버에서 PII 익명화 + auth 계정 삭제까지 수행한다. 성공 후 호출 측이 로그아웃.
  /// 실패 코드별 메시지는 함수가 내려준 본문([FunctionException.details])을 우선 사용.
  Future<void> deleteAccount({required String reason, String? detail}) async {
    try {
      final res = await _client.functions.invoke(
        'delete-account',
        body: {
          'reason': reason,
          if (detail != null && detail.trim().isNotEmpty)
            'detail': detail.trim(),
        },
      );
      final data = res.data;
      final ok = data is Map && data['ok'] == true;
      if (!ok) {
        final msg = (data is Map && data['message'] is String)
            ? data['message'] as String
            : '탈퇴 처리에 실패했습니다. 잠시 후 다시 시도해 주세요.';
        throw SettingsFailure(msg);
      }
    } on SettingsFailure {
      rethrow;
    } on FunctionException catch (e) {
      // .details = 함수가 내려준 JSON 본문(코드별 메시지 포함).
      final det = e.details;
      final msg = (det is Map && det['message'] is String)
          ? det['message'] as String
          : '탈퇴 처리에 실패했습니다. 잠시 후 다시 시도해 주세요.';
      throw SettingsFailure(msg, cause: e);
    } catch (e) {
      // 네트워크/미배포 등 — 일반 예외.
      throw SettingsFailure(
        '네트워크 오류로 탈퇴를 처리하지 못했습니다. 잠시 후 다시 시도해 주세요.',
        cause: e,
      );
    }
  }
}
