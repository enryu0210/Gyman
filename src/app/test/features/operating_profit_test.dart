import 'dart:convert';

import 'package:archive/archive.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gyman/domain/monthly_profit.dart';
import 'package:gyman/features/admin/reports/operating_expense.dart';
import 'package:gyman/features/admin/reports/report_workbook.dart';

import 'gallery/capture.dart';
import 'gallery/monthly_report_data.dart';

void main() {
  final month = DateTime(2026, 12);
  test('정산과 운영비를 한 번씩 차감하고 손익분기 매출을 1원 단위로 올린다', () async {
    final repo = SampleReport();
    repo.expenses.seed();
    final report = await repo.load(month);
    final p = report.profit;
    expect(report.expenses.salaries, 1000000);
    expect(report.expenses.total, 2080000);
    expect((p.fixed, p.otherVariable, p.settlement), (1900000, 180000, 504000));
    expect((p.totalCost, p.profit, p.breakEven), (2584000, 396000, 2466028));
    expect(p.margin, closeTo(396000 / 2980000, 0.000001));
    final zip = ZipDecoder().decodeBytes(
      buildReportWorkbook(report),
      verify: true,
    );
    String sheet(int n) =>
        utf8.decode(zip.findFile('xl/worksheets/sheet$n.xml')!.content);
    expect(sheet(1), contains('<v>2466028</v>'));
    expect(sheet(1), contains('<v>396000</v>'));
    expect(sheet(4), contains('러닝머신 정비'));
    expect(sheet(4), contains('<v>2080000</v>'));
    expect(sheet(4), isNot(contains('trainer_id')));
  });

  test('미입력, 명시적 0원, 미완성 정산과 매출 없는 적자 월을 구분한다', () async {
    final repo = SampleReport();
    expect((await repo.load(month)).profit.profit, isNull);
    repo.expenses.zero = true;
    final zero = (await repo.load(month)).profit;
    expect(zero.profit, 2476000);
    expect(zero.breakEven, 0);
    repo.incomplete = true;
    expect((await repo.load(month)).profit.profit, isNull);
    repo
      ..incomplete = false
      ..empty = true;
    repo.expenses
      ..zero = false
      ..seed();
    final none = (await repo.load(month)).profit;
    expect(none.profit, -2080000);
    expect(none.margin, isNull);
    expect(none.breakEven, isNull);
    for (final cost in [1000, 1200]) {
      final loss = MonthlyProfit(
        sales: 1000,
        settlement: cost,
        fixed: 100,
        otherVariable: 0,
      );
      expect(loss.profit, isNegative);
      expect(loss.breakEven, isNull);
      expect(loss.breakEvenNote, contains('변동비'));
    }
    const large = MonthlyProfit(
      sales: 10000000000,
      settlement: 1000000000,
      fixed: 3000000000,
      otherVariable: 0,
    );
    expect(large.breakEven, 3333333334);
  });

  test('기본급 저장 요청에는 정산 기준이나 입력한 이름이 들어가지 않는다', () {
    const edit = ExpenseChange(
      ExpenseAction.edit,
      id: 'e1',
      trainerId: 't',
      category: ExpenseCategory.salary,
      fixed: true,
      amount: 600000,
    );
    expect(edit.params, {
      'p_action': 'edit',
      'p_id': 'e1',
      'p_category': 'salary',
      'p_amount': 600000,
      'p_fixed': true,
      'p_trainer_id': 't',
    });
  });

  Future<Capture> open(WidgetTester tester, SampleReport repo) async {
    final app = Capture(tester, '');
    await app.open(monthlyReportData(repo));
    await app.tap('월별 경영 리포트');
    await app.tap('운영비·손익');
    return app;
  }

  Future<void> waitForNotice(WidgetTester tester, Capture app) async {
    await tester.pump(const Duration(seconds: 5));
    await app.settle();
  }

  testWidgets('작은 화면에서 비용 추가, 수정, 삭제 취소와 삭제 후 재계산', (tester) async {
    final repo = SampleReport();
    final app = await open(tester, repo);
    tester.view.physicalSize = const Size(320, 630);
    await app.settle();
    await app.tap('운영비 추가');
    await tester.enterText(find.byType(TextFormField).first, '본관 임대료');
    await tester.enterText(find.byType(TextFormField).last, '-5');
    await app.tap('비용 저장');
    expect(repo.expenses.entries, isEmpty);
    await tester.enterText(find.byType(TextFormField).last, '800,000');
    await app.tap('비용 저장');
    await waitForNotice(tester, app);
    expect(find.text('1,676,000원'), findsOneWidget);
    await app.scrollTo('본관 임대료');
    await tester.tap(find.byTooltip('본관 임대료 수정'));
    await app.settle();
    await tester.enterText(find.byType(TextFormField).last, '910000');
    await app.tap('비용 저장');
    await waitForNotice(tester, app);
    expect(repo.expenses.entries.single['amount'], 910000);
    await app.scrollTo('본관 임대료');
    await tester.tap(find.byTooltip('본관 임대료 삭제'));
    await app.settle();
    await app.tap('돌아가기');
    expect(repo.expenses.entries, hasLength(1));
    await tester.tap(find.byTooltip('본관 임대료 삭제'));
    await app.settle();
    await app.tap('삭제');
    expect(repo.expenses.entries, isEmpty);
    expect(find.text('계산 보류'), findsOneWidget);
  });

  testWidgets('기본급은 트레이너 선택이 필수이고 중복은 거절한다', (tester) async {
    final repo = SampleReport();
    final app = await open(tester, repo);
    for (final attempt in [1, 2]) {
      await app.tap('운영비 추가');
      await tester.tap(find.byType(DropdownButton<ExpenseCategory>));
      await app.settle();
      await app.tap('트레이너 기본급');
      await tester.enterText(find.byType(TextFormField).last, '600000');
      await app.tap('비용 저장');
      expect(find.text('소속 트레이너를 선택해 주세요.'), findsOneWidget);
      await tester.tap(find.byType(DropdownButton<String>));
      await app.settle();
      await app.tap('강현우');
      await app.tap('비용 저장');
      expect(repo.expenses.entries, hasLength(1));
      if (attempt == 1) {
        await waitForNotice(tester, app);
      } else {
        expect(find.text('이미 기본급을 등록한 트레이너입니다.'), findsOneWidget);
      }
    }
  });

  testWidgets('전월 고정비는 확인 후 한 번만 복사하고 다른 달에는 영향을 주지 않는다', (tester) async {
    final repo = SampleReport();
    repo.expenses.seed(preview: true);
    final app = await open(tester, repo);
    await app.tap('전월 고정비 가져오기 4건');
    expect(find.text('합계 1,900,000원'), findsOneWidget);
    await app.tap('돌아가기');
    expect(repo.expenses.entries, isEmpty);
    await app.tap('전월 고정비 가져오기 4건');
    await app.tap('4건 가져오기');
    expect(repo.expenses.entries, hasLength(4));
    expect(find.text('전월 고정비 가져오기 4건'), findsNothing);
    expect(find.text('576,000원'), findsOneWidget);
    await tester.tap(find.byTooltip('이전 달'));
    await app.settle();
    expect(find.text('계산 보류'), findsOneWidget);
  });

  testWidgets('0원 확인을 취소할 수 있고 통신이 끊기면 서버 값을 다시 읽는다', (tester) async {
    final repo = SampleReport();
    final app = await open(tester, repo);
    repo.expenses.loseResponse = true;
    await app.tap('이번 달 운영비 0원 확인');
    await app.tap('0원 확인');
    expect(find.textContaining('통신이 끊겼습니다'), findsOneWidget);
    expect(find.text('2,476,000원'), findsOneWidget);
    await waitForNotice(tester, app);
    repo.expenses.loseResponse = false;
    await app.tap('0원 확인 취소');
    await app.tap('확인 취소');
    expect(repo.expenses.zero, isFalse);
    expect(find.text('계산 보류'), findsOneWidget);
  });
}
