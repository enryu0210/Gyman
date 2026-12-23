import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gyman/features/auth/auth_providers.dart';
import 'package:gyman/features/auth/auth_repository.dart';
import 'package:gyman/features/auth/claim_member_screen.dart';
import 'package:gyman/features/auth/role_repository.dart';
import 'package:gyman/features/settings/settings_providers.dart';
import 'package:gyman/features/settings/settings_repository.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show User;

// 외부 인증을 완료하고 앱에 돌아온 시점부터 화면 동작을 확인한다.
class _Auth extends Fake implements AuthRepository {
  _Auth(String provider)
    : currentUser = User(
        id: 'test',
        appMetadata: {'provider': provider},
        userMetadata: const {},
        aud: 'authenticated',
        createdAt: '2026-12-17T00:00:00Z',
      );

  @override
  final User currentUser;
}

class _Consent extends Fake implements SettingsRepository {
  final choices = <bool?>[];
  bool shouldFail = false;

  @override
  Future<void> recordConsent({bool? sensitiveAgreed}) async {
    if (shouldFail) throw const SettingsFailure('테스트용 저장 실패');
    choices.add(sensitiveAgreed);
  }
}

class _Role extends Fake implements RoleRepository {
  final codes = <String>[];

  @override
  Future<String?> claimMemberProfile(String code) async {
    codes.add(code);
    return 'test';
  }
}

void main() {
  test('웹 인증 복귀는 기존 인증 코드와 화면 경로를 제외한다', () {
    final page = Uri.parse(
      'http://127.0.0.1:3000/demo/?code=sample#/member/home',
    );
    expect(webAuthReturnUrl(page), 'http://127.0.0.1:3000/demo/');
  });
  for (final provider in ['kakao', 'google', 'email']) {
    testWidgets('$provider 인증 후 동의 저장에 실패하면 연결을 멈추고 재시도 시 선택값을 보존한다', (
      tester,
    ) async {
      final auth = _Auth(provider);
      final settings = _Consent();
      final role = _Role();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            authStateProvider.overrideWith(
              (_) => Stream.value(auth.currentUser),
            ),
            authRepositoryProvider.overrideWithValue(auth),
            settingsRepositoryProvider.overrideWithValue(settings),
            roleRepositoryProvider.overrideWithValue(role),
          ],
          child: const MaterialApp(home: ClaimMemberScreen()),
        ),
      );
      await tester.pumpAndSettle();
      expect(settings.choices, isEmpty);
      final box = find.byType(Checkbox);
      if (provider == 'email') {
        expect(tester.widget<Checkbox>(box).value, isFalse);
        await tester.ensureVisible(box);
        await tester.tap(box);
        await tester.pumpAndSettle();
      } else {
        expect(box, findsNothing);
      }

      await tester.enterText(find.byType(TextField), 'ABC12345');
      final submit = find.text('연결하기');
      Future<void> connect() async {
        await tester.ensureVisible(submit);
        await tester.tap(submit);
        await tester.pumpAndSettle();
      }

      // 저장에 실패한 경우 코드를 소모하지 않아야 같은 화면에서 재시도할 수 있다.
      settings.shouldFail = true;
      await connect();
      expect(role.codes, isEmpty);
      expect(find.textContaining('연결 중 오류'), findsOneWidget);
      settings.shouldFail = false;
      await connect();
      expect(settings.choices, [provider == 'email' ? true : null]);
      expect(role.codes, ['ABC12345']);
    });
  }
}
