import 'dart:convert';

import 'package:archive/archive.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gyman/features/admin/reports/monthly_report.dart';
import 'package:gyman/features/admin/reports/report_workbook.dart';

import 'gallery/capture.dart';
import 'gallery/monthly_report_data.dart';

void main() {
  final month = DateTime(2026, 12);
  test('전월 대비 증감액과 회원 비율, 정산 비용과 잔여 매출을 계산한다', () async {
    final r = await SampleReport().load(month);
    expect((r.sales, r.previous, r.difference), (2980000, 2400000, 580000));
    expect(r.movement, contains('24.2%'));
    expect(
      (r.contracts, r.lessons, r.incentive, r.teaching),
      (3, 12, 169000, 335000),
    );
    expect((r.cost, r.balance), (504000, 2476000));
    expect(r.rates.map((m) => m.display), ['66.7%', '50.0%', '20.0%']);
    expect(r.trainers.fold<int>(0, (sum, t) => sum + t.balance!), r.balance);
    expect(
      TrainerResult.fromJson({
        'name': '대강',
        'assigned': true,
        'contracts': 0,
        'lessons': 1,
        'unknown': 0,
        'sales': 0,
        'incentive': 0,
        'teaching': 35000,
      }).balance,
      -35000,
    );
  });

  test('비교 불가, 대상 없음, 정산 미완료를 0원과 구분한다', () async {
    final repo = SampleReport()..zeroPrior = true;
    var r = await repo.load(month);
    expect(r.growth, isNull);
    expect(r.difference, r.sales);
    repo
      ..zeroPrior = false
      ..missingPrice = true;
    r = await repo.load(month);
    expect(r.growth, isNull);
    expect(r.difference, isNull);
    expect(r.balance, isNull);
    repo
      ..missingPrice = false
      ..incomplete = true;
    r = await repo.load(month);
    expect(r.trainers.first.cost, 319000);
    expect(r.cost, isNull);
    repo
      ..incomplete = false
      ..empty = true;
    r = await repo.load(month);
    expect(r.rates.every((m) => m.ratio == null), isTrue);
    expect((r.cost, r.balance), (0, 0));
    expect(r.state, '실적 없음');
  });

  test('서버 합계와 트레이너별 매출 합이 다르면 보고서를 만들지 않는다', () async {
    final data = jsonDecode((await SampleReport().load(month)).revision);
    data['trend'][5]['sales'] = 1;
    expect(() => MonthlyReport.fromJson(data), throwsFormatException);
  });

  test('직원명은 수식이 되지 않고 금액은 숫자인 엑셀 시트 네 개를 만든다', () async {
    final repo = SampleReport()..name = '=1+2 & <테스트>\u0001';
    final zip = ZipDecoder().decodeBytes(
      buildReportWorkbook(await repo.load(month)),
      verify: true,
    );
    String sheet(int n) =>
        utf8.decode(zip.findFile('xl/worksheets/sheet$n.xml')!.content);
    expect(sheet(1), contains('<v>2476000</v>'));
    expect(sheet(2), contains('<v>580000</v>'));
    expect(sheet(3), contains('=1+2 &amp; &lt;테스트&gt;'));
    expect(sheet(3), isNot(contains('<f>')));
    expect(sheet(3), isNot(contains('\u0001')));
    expect(sheet(3), contains('<v>319000</v>'));
    expect(sheet(4), contains('운영비 미입력'));
  });

  Future<Capture> open(WidgetTester tester, SampleReport repo) async {
    final app = Capture(tester, '');
    await app.open(monthlyReportData(repo));
    await app.tap('월별 경영 리포트');
    return app;
  }

  testWidgets('좁은 화면에서 월 이동과 그래프 선택, 트레이너별 보기와 다운로드를 확인한다', (tester) async {
    final repo = SampleReport();
    final app = await open(tester, repo);
    tester.view.physicalSize = const Size(320, 630);
    await app.settle();
    expect(
      tester
          .widget<IconButton>(
            find.byWidgetPredicate(
              (widget) => widget is IconButton && widget.tooltip == '다음 달',
            ),
          )
          .onPressed,
      isNull,
    );
    await app.tap('7월');
    expect(find.textContaining('1,480,000원'), findsOneWidget);
    await tester.tap(find.byTooltip('이전 달'));
    await app.settle();
    expect(repo.months.last, DateTime(2026, 11));
    await app.tap('트레이너별');
    expect(find.text('강현우'), findsOneWidget);
    await app.tap('엑셀 다운로드');
    expect(repo.fileName, 'Gyman_월별경영리포트_2026-11.xlsx');
    expect(repo.file!.length, greaterThan(1000));
    expect(repo.writes, 1);
  });

  testWidgets('조회 오류 복구 후 값이 바뀌면 엑셀 저장을 멈추고 해당 월 정산을 연다', (tester) async {
    final repo = SampleReport()..fail = true;
    final app = await open(tester, repo);
    expect(find.text('엑셀 다운로드'), findsNothing);
    repo.fail = false;
    await app.tap('다시 시도');
    repo.incomplete = true;
    await app.tap('엑셀 다운로드');
    expect(repo.writes, 0);
    expect(find.textContaining('기준 미설정 1명'), findsOneWidget);
    await app.tap('해당 월 정산 보기');
    expect(repo.settlements.months.last, month);
  });

  testWidgets('저장창 취소를 성공으로 표시하지 않고 저장 오류 시 다시 시도할 수 있다', (tester) async {
    final repo = SampleReport()..cancelled = true;
    final app = await open(tester, repo);
    await app.tap('엑셀 다운로드');
    expect(find.text('엑셀 파일을 저장했습니다.'), findsNothing);
    repo
      ..cancelled = false
      ..saveFailed = true;
    await app.tap('엑셀 다운로드');
    expect(find.textContaining('저장하지 못했습니다'), findsOneWidget);
    repo.saveFailed = false;
    await app.tap('엑셀 다운로드');
    expect(repo.writes, 1);
  });
}
