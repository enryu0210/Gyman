import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gyman/domain/models/enums.dart';
import 'package:gyman/features/auth/auth_providers.dart';
import 'package:gyman/features/auth/role_repository.dart';
import 'package:gyman/features/operator/deletion_reasons_screen.dart';
import 'package:gyman/features/operator/operator_providers.dart';
import 'package:gyman/features/operator/center_invitation.dart';
import 'package:gyman/features/operator/operator_repository.dart';

import 'gallery/capture.dart';
import 'gallery/operator_data.dart';
import 'gallery/role_data.dart';
import 'redesign_samples.dart';

class _Operations extends Fake implements OperatorRepository {
  final writes = <String>[];

  @override
  Future<void> resolveIncident(String id) async => writes.add(id);

  @override
  Future<void> reportIncident(String title) async => writes.add(title);

  @override
  Future<String> addCenter(String name) async {
    writes.add(name);
    return 'new-center';
  }

  @override
  Future<CenterInvitations> invites(String centerId) async =>
      CenterInvitations.fromJson({'manager_count': 0, 'invites': []});

  @override
  Future<void> recordSubscription(
    ServiceCenter center,
    Subscription subscription,
    Payment payment,
  ) async => writes.add(
    '${center.id}/${center.revision}/${subscription.name}/${payment.name}',
  );
}

void main() {
  test('센터 미배정, 겸직 운영자, 서로 충돌하는 권한은 관리 화면을 열지 않는다', () {
    for (final info in const [
      UserRoleInfo(role: UserRole.admin, isAdmin: true),
      UserRoleInfo(
        role: UserRole.admin,
        isAdmin: true,
        adminCenterId: 'a',
        isServiceOperator: true,
      ),
      UserRoleInfo(
        role: UserRole.trainer,
        isAdmin: true,
        isServiceOperator: true,
      ),
      UserRoleInfo(
        role: UserRole.member,
        isAdmin: false,
        isServiceOperator: true,
      ),
    ]) {
      expect(info.managementAccess, ManagementAccess.none);
    }
  });

  testWidgets('센터 관리자는 운영자 주소를 직접 열어도 자신의 센터로 돌아온다', (tester) async {
    final app = Capture(tester, '');
    await app.open(adminData());
    for (final page in [
      'dashboard',
      'centers',
      'incidents',
      'support',
      'deletions',
    ]) {
      await app.route('/operator/$page', tab: true);
      expect(app.router.state.matchedLocation, '/admin/dashboard');
      expect(find.text('Gyman 서비스 운영'), findsNothing);
    }
    await app.route('/admin/support');
    expect(find.text('센터 문의함'), findsOneWidget);
    expect(find.text('센터 미배정만 보기'), findsNothing);
    expect(find.text('탈퇴 사유'), findsNothing);
  });

  testWidgets('서비스 운영자는 센터 규정과 PT 대시보드에 접근할 수 없다', (tester) async {
    final app = Capture(tester, '');
    await app.open(operatorData());
    expect(find.text('Gyman 서비스 운영'), findsOneWidget);
    for (final page in ['dashboard', 'center', 'support']) {
      await app.route('/admin/$page', tab: true);
      expect(app.router.state.matchedLocation, '/operator/dashboard');
      expect(find.text('센터 설정'), findsNothing);
    }
    await app.tap('전체 문의함');
    expect(find.text('센터 미배정'), findsOneWidget);
    expect(find.text('그라운드짐 성수점'), findsOneWidget);
    await app.tap('센터 미배정만 보기');
    expect(find.text('센터 미배정'), findsOneWidget);
    expect(find.text('그라운드짐 성수점'), findsNothing);
  });

  testWidgets('관리자 프로필만 있고 업무 배정 전이면 설정에서 문의와 로그아웃만 안내한다', (tester) async {
    final app = Capture(tester, '');
    await app.open(samples(role: UserRole.admin));
    expect(app.router.state.matchedLocation, '/settings');
    await app.route('/admin/center', tab: true);
    expect(find.text('관리 권한을 확인할 수 없습니다.'), findsOneWidget);
    expect(find.text('문의하기'), findsOneWidget);
  });

  testWidgets('운영 권한을 회수하면 탈퇴 상세 내용이 사라지고 새 조회를 보내지 않는다', (tester) async {
    final active = StateProvider((ref) => true);
    var reads = 0;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          managementScopeProvider.overrideWith(
            (ref) => ref.watch(active)
                ? (userId: 'op', centerId: null, isServiceOperator: true)
                : null,
          ),
          recentDeletionReasonsProvider.overrideWith((ref) async {
            reads++;
            return [
              (reason: 'privacy', detail: '상세 사유', createdAt: DateTime(2026)),
            ];
          }),
        ],
        child: const MaterialApp(home: DeletionReasonsScreen()),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('상세 사유'), findsOneWidget);
    final context = tester.element(find.byType(DeletionReasonsScreen));
    ProviderScope.containerOf(
      context,
      listen: false,
    ).read(active.notifier).state = false;
    await tester.pumpAndSettle();
    expect(find.text('상세 사유'), findsNothing);
    expect(find.text('서비스 운영자만 볼 수 있습니다.'), findsOneWidget);
    expect(reads, 1);
  });

  testWidgets('센터 등록 및 연체 필터와 수납 상태 변경에 기존 기록 번호를 사용한다', (tester) async {
    final app = Capture(tester, '');
    final repo = _Operations();
    await app.open([
      ...operatorData(),
      operatorRepositoryProvider.overrideWithValue(repo),
    ]);
    await app.tap('센터 및 구독');
    await app.tap('센터 등록');
    await tester.enterText(find.byType(TextField).last, '  마포점  ');
    await app.tap('등록');
    expect(repo.writes, ['마포점']);
    expect(find.text('센터 관리자 초대'), findsOneWidget);
    expect(find.text('마포점'), findsOneWidget);
    await app.tap('닫기');
    await app.tap('연체만 보기');
    expect(find.text('그라운드짐 성수점'), findsNothing);
    await app.tap('밸런스 스튜디오');
    await app.tap('연체');
    await app.tap('수납 완료');
    await app.tap('기록 저장');
    expect(repo.writes, ['마포점', 'b/7/active/paid']);
  });

  testWidgets('장애 등록과 해결 확정만 저장한다', (tester) async {
    final app = Capture(tester, '');
    final repo = _Operations();
    await app.open([
      ...operatorData(),
      operatorRepositoryProvider.overrideWithValue(repo),
    ]);
    await app.tap('서비스 장애');
    await app.tap('장애 등록');
    await tester.enterText(find.byType(TextField), '  알림 지연  ');
    await app.tap('등록');
    await app.tap('해결');
    await app.tap('취소');
    expect(repo.writes, ['알림 지연']);
    await app.tap('해결');
    await app.tap('해결 완료');
    expect(repo.writes, ['알림 지연', 'delay']);
  });
}
