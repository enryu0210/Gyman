import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gyman/features/security/account_security.dart';
import 'package:gyman/features/security/security_screen.dart';
import 'package:gyman/features/security/verification_screen.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

// 화면 시험에서는 가상 등록 정보로만 그린다. 서버 검증은 별도 격리 웹 시험에서 한다.
class _FakeSecurity extends Fake implements SecurityRepository {
  String? ended, reviewed;
  var attempts = 0;

  @override
  Future<AuthMFAEnrollResponse> startEnrollment() async =>
      const AuthMFAEnrollResponse(
        id: 'sample',
        type: FactorType.totp,
        totp: TOTPEnrollment(
          qrCode: '',
          secret: 'sample-only',
          uri: 'otpauth://totp/Gyman:example?secret=SAMPLE',
        ),
      );

  @override
  Future<void> verify(String code, {String? enrollmentId}) async {
    attempts++;
    throw StateError('서버 내부 오류 원문');
  }

  @override
  Future<List<LoginDevice>> devices() async => [
    for (final id in ['self', 'other'])
      if (ended != id)
        (
          id: id,
          title: '브라우저 $id',
          current: id == 'self',
          verified: true,
          started: DateTime(2026),
          recent: DateTime(2026),
        ),
  ];

  @override
  Future<List<SecurityNotice>> alerts() async => [
    (
      id: 'alert',
      kind: 'many_reports',
      own: false,
      reviewed: reviewed != null,
      reference: '01234567',
      created: DateTime(2026),
      quantity: 3,
    ),
  ];

  @override
  Future<bool> endSession(String id) async {
    ended = id;
    return true;
  }

  @override
  Future<void> markReviewed(String id) async {
    reviewed = id;
  }
}

Future<_FakeSecurity> _show(WidgetTester tester, AccessStep step) async {
  final fake = _FakeSecurity();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        accountCheckProvider.overrideWith(
          (ref) async => (userId: 'sample', step: step),
        ),
        securityRepositoryProvider.overrideWithValue(fake),
      ],
      child: MaterialApp(
        home: step == AccessStep.ready
            ? const SecurityScreen()
            : const VerificationScreen(),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return fake;
}

void main() {
  testWidgets('첫 등록은 직접 시작해야 QR을 표시하며 키는 접어 둔다', (tester) async {
    await _show(tester, AccessStep.enroll);
    expect(find.byType(TextField), findsNothing);
    await tester.tap(find.text('등록용 QR 표시'));
    await tester.pumpAndSettle();
    expect(find.text('직접 입력할 등록 키 보기'), findsOneWidget);
    expect(find.byType(SelectableText), findsNothing);
    expect(find.byType(TextField), findsOneWidget);
  });
  testWidgets('번호 길이를 확인하고 틀린 번호와 내부 오류는 화면에 남기지 않는다', (tester) async {
    final fake = await _show(tester, AccessStep.challenge);
    final field = find.byType(TextField);
    await tester.enterText(field, '12');
    await tester.tap(find.text('인증하기'));
    await tester.pumpAndSettle();
    expect(fake.attempts, 0);
    await tester.enterText(field, '123456');
    await tester.tap(find.text('인증하기'));
    await tester.pumpAndSettle();
    expect(fake.attempts, 1);
    expect(tester.widget<TextField>(field).controller!.text, isEmpty);
    expect(find.textContaining('서버 내부 오류'), findsNothing);
    expect(find.textContaining('새로 표시된'), findsOneWidget);
  });
  testWidgets('원격으로 종료된 세션은 다시 로그인하도록 안내한다', (tester) async {
    await _show(tester, AccessStep.revoked);
    expect(find.text('로그인 화면으로'), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
  });
  testWidgets('다른 로그인만 종료할 수 있고 확인 전에는 유지한다', (tester) async {
    final fake = await _show(tester, AccessStep.ready);
    expect(find.text('이 기기'), findsOneWidget);
    expect(find.text('종료'), findsOneWidget);
    await tester.tap(find.text('종료'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('취소'));
    await tester.pumpAndSettle();
    expect(fake.ended, isNull);
    await tester.tap(find.text('종료'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('로그아웃'));
    await tester.pumpAndSettle();
    expect(fake.ended, 'other');
    expect(find.text('종료'), findsNothing);
    expect(find.text('이 기기'), findsOneWidget);
  });
  testWidgets('보고서 요청 알림 확인 후에는 확인 완료로 표시한다', (tester) async {
    final fake = await _show(tester, AccessStep.ready);
    expect(find.text('5분 동안 보고서 내보내기 3회 요청'), findsOneWidget);
    final button = find.text('확인했어요');
    await tester.ensureVisible(button);
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(fake.reviewed, 'alert');
    expect(find.text('확인 완료'), findsOneWidget);
  });
}
