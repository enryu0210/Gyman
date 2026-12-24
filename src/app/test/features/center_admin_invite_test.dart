import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gyman/features/auth/auth_providers.dart';
import 'package:gyman/features/auth/auth_repository.dart';
import 'package:gyman/features/auth/claim_member_screen.dart';
import 'package:gyman/features/auth/role_repository.dart';
import 'package:gyman/features/operator/center_invitation.dart';
import 'package:gyman/features/operator/operator_providers.dart';
import 'package:gyman/features/settings/settings_providers.dart';
import 'package:gyman/features/settings/settings_screen.dart';
import 'package:gyman/domain/models/enums.dart';
import 'package:gyman/features/settings/settings_repository.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show User;

import 'gallery/capture.dart';
import 'gallery/invitation_data.dart';
import 'gallery/operator_data.dart';

const user = User(
  id: 'person',
  email: 'studio@example.test',
  appMetadata: {},
  userMetadata: {},
  aud: 'test',
  createdAt: '2026-12-19',
);

class _Auth extends Fake implements AuthRepository {
  int created = 0;
  bool confirm = false;
  @override
  User? get currentUser => confirm || created == 0 ? null : user;
  @override
  Future<String?> signUp({
    required String email,
    required String password,
  }) async {
    created++;
    return currentUser?.id;
  }
}

class _Roles extends Fake implements RoleRepository {
  int accepted = 0;
  int members = 0;
  @override
  Future<String?> previewStaffInvite(String code, String email) async =>
      const ['ADM-EXAMPLE', 'TRN-EXAMPLE'].contains(code.toUpperCase()) &&
          email == user.email
      ? '가 센터'
      : null;
  @override
  Future<String?> acceptStaffInvite(String code) async {
    accepted++;
    return 'studio';
  }

  @override
  Future<bool> verifyInviteCode(String code, String email) async =>
      code == '12345678';
  @override
  Future<String?> claimMemberProfile(String code) async {
    members++;
    return 'member';
  }
}

class _Consent extends Fake implements SettingsRepository {
  @override
  Future<void> recordConsent({bool? sensitiveAgreed}) async {}
}

void main() {
  test('메일 앱에 한 명의 수신자와 한글 센터명, 코드, 만료 시각을 정확히 전달한다', () {
    final issued = IssuedInvite(
      code: 'ADM-EXAMPLE',
      expiresAt: DateTime.utc(2026, 12, 19, 17),
    );
    final uri = issued.mail('Gyman & PT #2', 'user+admin@example.test');
    expect(uri.scheme, 'mailto');
    expect(uri.path, 'user+admin@example.test');
    expect(uri.queryParameters['body'], issued.message('Gyman & PT #2'));
    expect(uri.queryParameters['body'], contains('ADM-EXAMPLE'));
    expect(uri.queryParameters['body'], contains('한국 시간'));
    for (final target in [
      'bad',
      'a@b.c,c@d.e',
      'a@b.c?bcc=other',
      'a@b.c\r\nBcc:d@e.f',
      'a%0d%0a@b.c',
    ]) {
      expect(() => issued.mail('센터', target), throwsFormatException);
    }
  });

  testWidgets('등록 직후 반환된 센터 번호로 발급하고 재발급과 취소를 확인한다', (tester) async {
    final repo = SampleInvitationRepository();
    final app = Capture(tester, '');
    await app.open([
      ...operatorData(),
      operatorRepositoryProvider.overrideWithValue(repo),
    ]);
    await app.tap('센터 및 구독');
    await app.tap('센터 등록');
    await tester.enterText(find.byType(TextField).last, '마포점');
    await app.tap('등록');
    await app.tap('초대장 만들기');
    expect(repo.calls, ['센터 마포점']);
    expect(find.text('관리자 이름과 이메일 주소를 확인해 주세요.'), findsOneWidget);
    await tester.enterText(find.byType(TextField).at(1), ' 윤지현 ');
    await tester.enterText(
      find.byType(TextField).last,
      ' Studio@Example.test ',
    );
    await app.tap('초대장 만들기');
    expect(repo.calls.last, '발급 new-center 윤지현 studio@example.test -');
    expect(find.text('초대 메일 작성'), findsOneWidget);
    await app.tap('초대 내역');
    expect(find.text('ADM-EXAMPLE-CODE-ONLY'), findsNothing);
    await app.tap('재발급');
    await app.tap('코드 재발급');
    expect(repo.calls.last, '발급 new-center 윤지현 studio@example.test invite');
    await app.tap('초대 내역');
    await app.tap('초대 취소');
    await app.tap('초대 취소');
    expect(repo.calls.last, '취소 invite');
    expect(find.text('윤지현 · 취소됨'), findsOneWidget);
    expect(find.text('재발급'), findsNothing);
  });

  testWidgets('기존 센터에서도 초대를 열고 닫으면 계정이나 초대가 생성되지 않는다', (tester) async {
    final repo = SampleInvitationRepository();
    final app = Capture(tester, '');
    await app.open([
      ...operatorData(),
      operatorRepositoryProvider.overrideWithValue(repo),
    ]);
    await app.tap('센터 및 구독');
    await tester.tap(find.text('관리자 초대').first);
    await app.settle();
    expect(find.text('센터 관리자 초대'), findsOneWidget);
    await app.tap('닫기');
    expect(repo.calls, isEmpty);
  });

  group('가입 시 직원 코드와 회원 코드를 구분한다', () {
    late _Auth auth;
    late _Roles roles;
    late ProviderContainer app;
    setUp(() async {
      auth = _Auth();
      roles = _Roles();
      app = ProviderContainer(
        overrides: [
          authRepositoryProvider.overrideWithValue(auth),
          settingsRepositoryProvider.overrideWithValue(_Consent()),
          roleRepositoryProvider.overrideWithValue(roles),
        ],
      );
      addTearDown(app.dispose);
      app.listen(signInControllerProvider, (_, _) {});
      await app.read(signInControllerProvider.future);
    });

    Future<bool> signup(String code, {bool agree = true}) => app
        .read(signInControllerProvider.notifier)
        .signUp(
          email: user.email!,
          password: 'test-only',
          inviteCode: code,
          confirmStaff: (center) async => agree && center == '가 센터',
        );

    test('잘못된 초대와 수락 취소는 가입 전에 멈춘다', () async {
      expect(await signup('ADM-WRONG'), isFalse);
      expect(await signup('ADM-EXAMPLE', agree: false), isFalse);
      expect(auth.created, 0);
      expect(roles.accepted, 0);
    });
    test('관리자 가입은 대상 센터 확인 후 한 번만 수락한다', () async {
      expect(await signup('adm-example'), isTrue);
      expect(auth.created, 1);
      expect(roles.accepted, 1);
      expect(roles.members, 0);
    });
    test('세션 발급 전에는 관리자 권한을 연결하지 않는다', () async {
      auth.confirm = true;
      expect(await signup('ADM-EXAMPLE'), isTrue);
      expect(roles.accepted, 0);
    });
    test('트레이너 초대는 동의 전 취소할 수 있고 회원 연결을 호출하지 않는다', () async {
      expect(await signup('TRN-EXAMPLE', agree: false), isFalse);
      expect(await signup('trn-example'), isTrue);
      expect(auth.created, 1);
      expect(roles.accepted, 1);
      expect(roles.members, 0);
    });
    test('일반 회원 가입은 원래 회원 연결 함수를 사용한다', () async {
      expect(await signup('12345678'), isTrue);
      expect(roles.members, 1);
      expect(roles.accepted, 0);
    });
  });

  testWidgets('기존 트레이너는 설정에서 수락하면 역할을 새로 읽고 초대 메뉴가 닫힌다', (tester) async {
    final roles = _Roles();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authStateProvider.overrideWith((ref) => Stream.value(user)),
          roleRepositoryProvider.overrideWithValue(roles),
          currentRoleInfoProvider.overrideWith(
            (ref) async => UserRoleInfo(
              role: UserRole.trainer,
              isAdmin: roles.accepted > 0,
              adminCenterId: roles.accepted > 0 ? 'studio' : null,
              resolvedForUserId: user.id,
            ),
          ),
        ],
        child: const MaterialApp(home: SettingsScreen()),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('센터 관리자 초대 수락'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'ADM-EXAMPLE');
    await tester.tap(find.text('센터 확인'));
    await tester.pumpAndSettle();
    expect(roles.accepted, 0);
    await tester.tap(find.text('수락하기'));
    await tester.pumpAndSettle();
    expect(roles.accepted, 1);
    expect(find.text('센터 관리자 초대 수락'), findsNothing);
    expect(find.text('근무 시간'), findsOneWidget);
  });

  testWidgets('미연결 사용자는 센터명을 보고 수락하기 전까지 관리자 권한이 생기지 않는다', (tester) async {
    final roles = _Roles();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authStateProvider.overrideWith((ref) => Stream.value(user)),
          roleRepositoryProvider.overrideWithValue(roles),
          settingsRepositoryProvider.overrideWithValue(_Consent()),
        ],
        child: const MaterialApp(home: ClaimMemberScreen()),
      ),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'ADM-EXAMPLE');
    await tester.tap(find.text('연결하기'));
    // 사용자의 확인을 기다리는 동안 뒤쪽 버튼의 로딩 애니메이션은 계속 돈다.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.textContaining('가 센터'), findsOneWidget);
    expect(roles.accepted, 0);
    await tester.tap(find.text('수락하기'));
    await tester.pumpAndSettle();
    expect(roles.accepted, 1);
    expect(roles.members, 0);
  });
}
