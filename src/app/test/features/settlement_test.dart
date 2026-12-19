import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gyman/features/admin/dashboard/admin_dashboard_repository.dart';
import 'package:gyman/features/admin/settlements/settlement.dart';
import 'package:gyman/features/admin/settlements/settlement_cards.dart';
import 'package:gyman/features/admin/settlements/settlement_repository.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gyman/features/auth/auth_providers.dart';

import 'gallery/capture.dart';
import 'gallery/settlement_data.dart';

void main() {
  test('요율과 원 단위는 반올림 없이 저장하고 잘못된 숫자를 거절한다', () {
    for (final bps in [0, 1, 10, 105, 509, 9999, 10000]) {
      expect(parseRate(rateLabel(bps)), bps);
    }
    for (final bad in ['', '100.01', '1.234', '-5', '5%', 'NaN']) {
      expect(parseRate(bad), isNull);
    }
    expect(parseWon('30,000'), 30000);
    expect(parseWon('0'), 0);
    for (final bad in ['3,00', '2.5', '-1', '2147483648', '']) {
      expect(parseWon(bad), isNull);
    }
  });

  test('인계 후 회원은 현재 담당자에게 남고 매출과 수업은 각각 집계된다', () {
    final data = AdminDashboardRepository.aggregate(
      [
        AdminContractRow(
          contractId: 'c',
          memberId: 'm',
          memberName: '회원',
          trainerId: 'b',
          trainerName: '현재',
          totalSessions: 20,
          usedSessions: 5,
          remainingSessions: 15,
          startDate: DateTime(2026),
          endDate: null,
          price: 1000000,
          doneCount: 5,
          noShowCount: 0,
        ),
      ],
      DateTime(2026, 12),
      credits: [
        PerformanceCredit.fromJson({
          'trainer_id': 'a',
          'name': '최초 판매자',
          'revenue': 1000000,
          'done_count': 3,
        }),
        PerformanceCredit.fromJson({
          'trainer_id': 'b',
          'name': '현재',
          'revenue': 0,
          'done_count': 2,
        }),
      ],
    );
    expect(data.summary.totalRevenue, 1000000);
    final first = data.trainerStats.first;
    expect(
      (first.trainerId, first.revenue, first.doneCount, first.memberCount),
      ('a', 1000000, 3, 0),
    );
    final next = data.trainerStats.last;
    expect(
      (next.trainerId, next.revenue, next.doneCount, next.memberCount),
      ('b', 0, 2, 1),
    );
  });

  test('서비스 운영자와 미배정 계정은 정산 저장소를 열 수 없다', () {
    for (final scope in <ManagementScope?>[
      null,
      (userId: 'operator', centerId: null, isServiceOperator: true),
    ]) {
      final container = ProviderContainer(
        overrides: [managementScopeProvider.overrideWithValue(scope)],
      );
      addTearDown(container.dispose);
      expect(
        () => container.read(settlementRepositoryProvider),
        throwsStateError,
      );
    }
  });

  testWidgets('미입력과 명시적 0을 구분하고 검토 후 확정과 취소를 처리한다', (tester) async {
    final repo = SampleSettlement()..rates.remove('a');
    final app = Capture(tester, '');
    await app.open(settlementData(repo));
    await app.tap('매출·수업 정산');
    expect(find.text('기준 미설정'), findsOneWidget);
    expect(
      tester
          .widget<FilledButton>(find.widgetWithText(FilledButton, '월 정산 확정'))
          .onPressed,
      isNull,
    );
    await app.tap('기준 설정');
    await tester.enterText(find.byType(TextFormField).first, '101');
    await app.tap('기준 저장');
    expect(repo.writes, 0);
    await tester.enterText(find.byType(TextFormField).first, '0');
    await tester.enterText(find.byType(TextFormField).last, '25,000');
    await app.tap('기준 저장');
    expect(repo.rates['a'], (bps: 0, fee: 25000));
    await app.tap('월 정산 확정');
    await app.tap('돌아가기');
    expect(repo.closed, isFalse);
    await app.tap('월 정산 확정');
    await app.tap('정산 확정');
    expect(repo.closed, isTrue);
    expect(find.text('기준 변경'), findsNothing);
    await app.tap('확정 취소');
    await app.tap('확정 취소');
    expect(repo.closed, isFalse);
    expect(repo.writes, 3);
  });

  testWidgets('회당 수업료 정산 전에 진행자 미지정을 보완한다', (tester) async {
    final repo = SampleSettlement()..unknown = true;
    final app = Capture(tester, '');
    await app.open(settlementData(repo));
    await app.tap('매출·수업 정산');
    await app.tap('담당자·금액 확인 필요 1건');
    await tester.tap(find.byType(SettlementLine).first);
    await app.settle();
    await tester.tap(find.byType(DropdownButton<String>));
    await app.settle();
    await app.tap('강현우');
    await app.tap('정정 저장');
    expect(repo.changes['lesson']?.trainerId, 'a');
    expect(find.text('담당자·금액 확인 필요 1건'), findsNothing);
    expect(find.textContaining('정정됨'), findsOneWidget);
  });

  testWidgets('조회 실패 복구와 다음 해 1월의 빈 내역, 작은 화면을 확인한다', (tester) async {
    final repo = SampleSettlement()..fail = true;
    final app = Capture(tester, '');
    await app.open(settlementData(repo));
    tester.view.physicalSize = const Size(320, 630);
    await app.settle();
    await app.tap('매출·수업 정산');
    repo.fail = false;
    await app.tap('다시 시도');
    expect(find.text('504,000원'), findsOneWidget);
    await tester.tap(find.byTooltip('다음 달'));
    await app.settle();
    expect(repo.months.last, DateTime(2027, 1));
    expect(find.textContaining('이번 달에 등록된'), findsOneWidget);
    await tester.tap(find.byTooltip('이전 달'));
    await app.settle();
    expect(repo.months.last, DateTime(2026, 12));
  });
}
