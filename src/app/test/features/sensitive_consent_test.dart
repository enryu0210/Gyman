import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gyman/core/config/app_info.dart';
import 'package:gyman/features/auth/auth_providers.dart';
import 'package:gyman/features/settings/sensitive_consent.dart';
import 'package:gyman/features/settings/sensitive_consent_tile.dart';
import 'package:gyman/features/settings/settings_repository.dart';
import 'package:gyman/features/trainer/member/health_permission.dart';

class _Repository extends Fake implements SensitiveConsentRepository {
  SensitiveConsent state = const SensitiveConsent(
    userId: 'member',
    revision: 0,
  );
  bool offline = false;
  bool conflict = false;
  final changes = <bool>[];

  @override
  Future<SensitiveConsent> fetch() async {
    if (offline) throw const SettingsFailure('연결 실패');
    return state;
  }

  @override
  Future<void> change(
    SensitiveConsent current, {
    required bool agree,
    bool acceptedRequiredTerms = false,
  }) async {
    if (conflict) throw const SettingsFailure('다른 기기에서 변경했습니다.');
    if (current.needsRegistration) expect(acceptedRequiredTerms, isTrue);
    changes.add(agree);
    state = SensitiveConsent(
      userId: current.userId,
      revision: changes.length,
      version: agree ? kSensitiveConsentVersion : null,
      agreedAt: agree ? DateTime(2026, 12, 23) : null,
      withdrawnAt: agree ? current.withdrawnAt : DateTime(2026, 12, 22),
    );
  }
}

Future<void> _open(WidgetTester tester, _Repository repo) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        authStateProvider.overrideWith((ref) => const Stream.empty()),
        sensitiveConsentRepositoryProvider.overrideWithValue(repo),
      ],
      child: const MaterialApp(home: Scaffold(body: SensitiveConsentTile())),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _tap(WidgetTester tester, String text) async {
  await tester.tap(find.text(text));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('미동의에서 동의, 철회 취소, 철회, 재동의까지 본인이 명시적으로 결정한다', (tester) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final repo = _Repository();
    await _open(tester, repo);
    expect(find.text('미동의'), findsOneWidget);
    await _tap(tester, '동의');
    expect(repo.changes, isEmpty);
    await _tap(tester, '동의하기');
    expect(find.text('동의함 · 2026.12.23'), findsOneWidget);
    await _tap(tester, '철회');
    expect(find.textContaining('자동 삭제되지 않습니다'), findsOneWidget);
    await _tap(tester, '취소');
    expect(repo.changes, [true]);
    await _tap(tester, '철회');
    await _tap(tester, '철회하기');
    expect(find.text('철회함 · 2026.12.22'), findsOneWidget);
    await _tap(tester, '재동의');
    await _tap(tester, '동의하기');
    expect(repo.changes, [true, false, true]);
    expect(find.text('철회'), findsOneWidget);
  });
  testWidgets('조회 실패와 저장 충돌을 미동의나 성공으로 표시하지 않는다', (tester) async {
    final repo = _Repository()..offline = true;
    await _open(tester, repo);
    expect(find.text('미동의'), findsNothing);
    repo.offline = false;
    await _tap(tester, '재시도');
    repo.conflict = true;
    await _tap(tester, '동의');
    await _tap(tester, '동의하기');
    expect(find.text('다른 기기에서 변경했습니다.'), findsOneWidget);
    expect(find.text('미동의'), findsOneWidget);
    expect(repo.changes, isEmpty);
  });
  testWidgets('과거 가입 동의 기록이 없으면 필수 약관을 별도로 확인한다', (tester) async {
    final repo = _Repository()
      ..state = const SensitiveConsent(userId: 'old', revision: null);
    await _open(tester, repo);
    await _tap(tester, '동의');
    expect(
      tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
      isNull,
    );
    await tester.tap(find.byType(Checkbox));
    await tester.pumpAndSettle();
    await _tap(tester, '동의하기');
    expect(repo.changes, [true]);
  });
  testWidgets('담당자가 상태를 다시 확인하면 동의 전 제한 안내가 사라진다', (tester) async {
    var allowed = false;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          healthPermissionProvider(
            'profile',
          ).overrideWith((ref) async => allowed),
        ],
        child: const MaterialApp(
          home: Scaffold(body: HealthPermissionNotice('profile')),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('건강정보 동의가 필요합니다'), findsOneWidget);
    allowed = true;
    await tester.tap(find.byTooltip('동의 상태 다시 확인'));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.refresh), findsNothing);
  });
}
