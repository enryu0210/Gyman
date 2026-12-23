import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gyman/domain/booking_hours.dart';
import 'package:gyman/domain/models/enums.dart';
import 'package:gyman/features/auth/auth_providers.dart';
import 'package:gyman/features/auth/role_repository.dart';
import 'package:gyman/features/trainer/booking/working_hours_repository.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show User;

import 'gallery/capture.dart';
import 'gallery/role_data.dart';
import 'gallery/roster_data.dart';

class _TrainerRoles extends Fake implements RoleRepository {
  bool accepted = false;

  @override
  Future<String?> previewStaffInvite(String code, String email) async =>
      RoleRepository.isTrainerCode(code) && email == 'coach@example.test'
      ? '가 센터'
      : null;
  @override
  Future<String?> acceptStaffInvite(String code) async {
    accepted = true;
    return 'studio';
  }
}

class _Hours extends Fake implements WorkingHoursRepository {
  @override
  Future<List<WorkingHours?>?> loadWeek() async => null;
}

// 라우터도 실제로 거쳐 미연결 계정에서 근무 시간 설정까지 전환되는지를 확인한다.
List<Override> _access(
  _TrainerRoles roles, {
  bool paused = false,
  bool manager = false,
}) => [
  ...accessDefaults(),
  authStateProvider.overrideWith(
    (_) => Stream.value(
      const User(
        id: 'coach',
        email: 'coach@example.test',
        appMetadata: {},
        userMetadata: {},
        aud: 'test',
        createdAt: '2026-12-19',
      ),
    ),
  ),
  currentRoleInfoProvider.overrideWith(
    (_) async => UserRoleInfo(
      role: roles.accepted
          ? UserRole.trainer
          : manager
          ? UserRole.admin
          : null,
      isAdmin: manager,
      adminCenterId: manager ? 'studio' : null,
      isTrainerPaused: paused,
      resolvedForUserId: 'coach',
    ),
  ),
  roleRepositoryProvider.overrideWithValue(roles),
  workingHoursRepositoryProvider.overrideWithValue(_Hours()),
];

void main() {
  test('초대장 제목과 가입 안내가 트레이너용이다', () async {
    final invite = await SampleRoster().issueInvite(
      'studio',
      '이준호',
      'coach@example.test',
    );
    final mail = invite.mail('가 센터', 'coach@example.test');
    expect(mail.queryParameters['subject'], 'Gyman 트레이너 초대');
    expect(mail.queryParameters['body'], contains('근무 시간'));
    expect(mail.queryParameters['body'], contains('TRN-'));
    expect(RoleRepository.isStaffCode(' trn-example '), isTrue);
    expect(RoleRepository.isAdminCode('TRN-EXAMPLE'), isFalse);
  });

  testWidgets('빈 센터에서도 초대, 재발급, 취소가 해당 센터로 이어진다', (tester) async {
    final repo = SampleRoster()..empty = true;
    final app = Capture(tester, '');
    await app.open(rosterData(repo));
    await app.tap('트레이너 관리');
    expect(find.textContaining('아직 소속'), findsOneWidget);
    await app.tap('트레이너 초대 · 내역');
    await tester.enterText(find.byType(TextField).first, ' 이준호 ');
    await tester.enterText(find.byType(TextField).last, 'bad');
    await app.tap('초대장 만들기');
    expect(repo.calls, isEmpty);
    await tester.enterText(find.byType(TextField).last, ' COACH@example.test ');
    await app.tap('초대장 만들기');
    expect(find.text('TRN-EXAMPLE-CODE-ONLY'), findsOneWidget);
    await app.tap('초대 내역');
    await app.tap('재발급');
    await app.tap('코드 재발급');
    await app.tap('초대 내역');
    await app.tap('초대 취소');
    await app.tap('초대 취소');
    expect(repo.calls, [
      '발급 studio 이준호 coach@example.test -',
      '발급 studio 이준호 coach@example.test inv',
      '취소 inv',
    ]);
    expect(find.textContaining('취소됨'), findsOneWidget);
  });

  testWidgets('담당 회원과 겸직자를 보호하고 연락처 수정·검색·중지·복귀를 확인한다', (tester) async {
    final repo = SampleRoster();
    final app = Capture(tester, '');
    await app.open(rosterData(repo));
    await app.tap('트레이너 관리');
    await app.tap('강현우');
    expect(find.text('10:00 – 19:00'), findsNWidgets(5));
    expect(find.textContaining('유효한 계약'), findsOneWidget);
    await app.tap('닫기');
    await app.tap('한지우');
    expect(find.textContaining('관리자를 겸하는'), findsOneWidget);
    await app.tap('닫기');
    await app.tap('이서연');
    await app.tap('정보 수정');
    await tester.enterText(find.byType(TextFormField).last, '012');
    await app.tap('저장');
    expect(repo.calls, isEmpty);
    await tester.enterText(find.byType(TextFormField).last, '010-1234-0000');
    await app.tap('저장');
    await tester.enterText(find.byType(TextField).first, '0101234');
    await app.settle();
    expect(find.text('강현우'), findsNothing);
    await app.tap('이서연');
    await app.tap('활동 중지');
    await app.tap('돌아가기');
    expect(repo.calls, ['수정 two']);
    await app.tap('활동 중지');
    await app.tap('활동 중지');
    await app.tap('중지 2');
    await app.tap('이서연');
    await app.tap('활동 재개');
    await app.tap('활동 재개');
    expect(repo.calls, ['수정 two', '중지 two true', '중지 two false']);
  });

  for (final manager in [false, true]) {
    testWidgets(
      '${manager ? '겸직 관리자' : '미연결 가입자'}가 센터 확인 후 수락하면 첫 근무 시간 설정으로 이동한다',
      (tester) async {
        final roles = _TrainerRoles();
        final app = Capture(tester, '');
        await app.open(_access(roles, manager: manager));
        if (manager) {
          await app.route('/settings');
          await app.tap('트레이너 초대 수락');
        }
        await tester.enterText(find.byType(TextField).last, 'TRN-EXAMPLE');
        await tester.tap(find.text(manager ? '센터 확인' : '연결하기'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
        expect(find.textContaining('가 센터'), findsOneWidget);
        expect(roles.accepted, isFalse);
        await tester.tap(find.text('수락하기'));
        await app.settle();
        expect(roles.accepted, isTrue);
        expect(find.text('근무 시간 설정'), findsOneWidget);
      },
    );
  }

  testWidgets('중지된 직원은 초대 입력 대신 복귀 안내를 보고 설정과 로그아웃에 접근할 수 있다', (tester) async {
    final app = Capture(tester, '');
    await app.open(_access(_TrainerRoles(), paused: true));
    expect(find.text('상태 다시 확인'), findsOneWidget);
    expect(find.text('연결하기'), findsNothing);
    await app.route('/settings');
    expect(find.text('회원 탈퇴'), findsNothing);
    expect(find.text('로그아웃'), findsOneWidget);
  });
}
