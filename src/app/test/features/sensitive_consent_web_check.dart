import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:gyman/core/config/app_info.dart';
import 'package:gyman/features/settings/sensitive_consent.dart';
import 'package:gyman/features/settings/settings_repository.dart';
import 'package:gyman/features/trainer/ai_review/ai_review_repository.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// 실제 회원 토큰으로 변경하고 담당자와 다른 회원의 세션에서 각각 확인한다.
Future<void> checkSensitiveConsent({
  required SupabaseClient member,
  required SupabaseClient coach,
  required SupabaseClient other,
  required String memberId,
}) async {
  final mine = SensitiveConsentRepository(member);
  final initial = await mine.fetch();
  final original = await member.from('user_consents').select().single();
  final review = AiReviewRepository(coach);
  final args = {'p_member_id': memberId};
  Future<bool> allowed() async =>
      await coach.rpc('member_sensitive_consent', params: args) == true;
  expect(initial.agreed, isTrue);
  expect(await allowed(), isTrue);
  expect(await other.rpc('member_sensitive_consent', params: args), isFalse);
  final draft = await review.generateCoachingDraft(memberId: memberId);
  await review.approve(draft.draftId);

  await expectLater(
    other.rpc(
      'set_my_sensitive_consent',
      params: {
        'p_expected_user': initial.userId,
        'p_expected_revision': initial.revision,
        'p_agree': false,
        'p_version': null,
      },
    ),
    throwsA(
      isA<PostgrestException>().having((e) => e.code, '다른 회원 변경 거부', '42501'),
    ),
  );
  await mine.change(initial, agree: false);
  // 가입 재시도와 옛 화면의 요청이 모두 도착해도 결정을 되돌리지 못한다.
  await SettingsRepository(member).recordConsent(sensitiveAgreed: true);
  await expectLater(
    mine.change(initial, agree: true),
    throwsA(isA<SettingsFailure>()),
  );
  final withdrawn = await mine.fetch();
  expect(withdrawn.agreed, isFalse);
  expect(withdrawn.version, isNull);
  expect(withdrawn.agreedAt, isNull);
  expect(withdrawn.withdrawnAt, isNotNull);
  expect(await allowed(), isFalse);
  expect(await coach.rpc('can_record_member_health', params: args), isFalse);
  await expectLater(
    review.markSent(draft.draftId),
    throwsA(isA<ReviewChanged>()),
  );
  await review.cancel(draft.draftId);

  final denied = throwsA(
    isA<PostgrestException>().having((e) => e.code, '추가 수집 거절', 'PT403'),
  );
  await expectLater(
    coach
        .from('member_profiles')
        .update({'injury_history': '추가 이력'})
        .eq('id', memberId),
    denied,
  );
  await expectLater(
    coach.from('body_measurements').insert({
      'member_id': memberId,
      'weight_kg': 60,
      'measured_at': '2026-01-05',
      'recorded_by': coach.auth.currentUser!.id,
    }),
    denied,
  );
  await expectLater(
    coach.storage
        .from('body-photos')
        .uploadBinary(
          '$memberId/blocked.jpg',
          Uint8List.fromList([255, 216, 255, 217]),
          fileOptions: const FileOptions(contentType: 'image/jpeg'),
        ),
    throwsA(isA<StorageException>()),
  );
  // 테스트용 수업에는 통증과 메모만 있다. 철회하면 남은 근거가 없어 생성 자체를 멈춘다.
  await expectLater(
    coach.functions.invoke('web-memo-check', body: {'memberId': memberId}),
    throwsA(
      isA<FunctionException>().having(
        (e) => e.details['code'],
        '메모 근거 없음',
        'no_record_content',
      ),
    ),
  );
  await mine.change(withdrawn, agree: true);
  final restored = await mine.fetch();
  expect(restored.agreed, isTrue);
  expect(restored.version, kSensitiveConsentVersion);
  expect(restored.agreedAt!.isAfter(withdrawn.withdrawnAt!), isTrue);
  expect(restored.withdrawnAt, withdrawn.withdrawnAt);
  expect(await allowed(), isTrue);
  expect(await coach.rpc('can_record_member_health', params: args), isTrue);
  final after = await member.from('user_consents').select().single();
  for (final field in ['terms_version', 'privacy_version', 'agreed_at']) {
    expect(after[field], original[field]);
  }
  final refreshed = await review.generateCoachingDraft(memberId: memberId);
  expect(refreshed.content, contains('같이 연습한 준비 동작'));
  await review.cancel(refreshed.draftId);
  final personal = await coach.functions.invoke(
    'web-memo-check',
    body: {'memberId': memberId},
  );
  expect(personal.data['content'], contains('가상 무릎 통증'));
}
