import 'dart:convert';

import 'package:archive/archive.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gyman/features/admin/payments/member_payment.dart';
import 'package:gyman/features/admin/reports/report_workbook.dart';

import 'gallery/capture.dart';
import 'gallery/monthly_report_data.dart';
import 'gallery/payment_data.dart';

void main() {
  test('동명이인과 복수 계약을 구분하고 수납 미확인·당일 예정은 연체에서 제외한다', () async {
    final repo = SamplePayments();
    repo.rows.last['name'] = '서지안';
    final book = await repo.load(null);
    expect(book.members.length, 5);
    expect(book.members.first.displayName, '서지안  #a13d7b20');
    expect(book.members.first.id, 'one');
    expect(
      (book.overdue, book.outstanding, book.unconfirmed),
      (400000, 1200000, 1),
    );
    final today = book.members.singleWhere(
      (m) => m.matches(PaymentFilter.today),
    );
    expect(today.contracts.length, 2);
    expect(today.net, 1500000);
    expect(today.overdue, 0);
    expect(
      book.members.singleWhere((m) => m.matches(PaymentFilter.upcoming)).next,
      DateTime(2026, 12, 20),
    );
    expect(
      book.members
          .singleWhere((m) => m.matches(PaymentFilter.unknown))
          .outstanding,
      0,
    );
  });

  test('누적 환불이 원결제를 초과한 응답을 거부한다', () async {
    final repo = SamplePayments();
    repo.rows.first['refunded'] = 600001;
    await expectLater(repo.load('one'), throwsFormatException);
  });

  test('월별 순수납과 엑셀에서 다음 달 환불, 매출 누락, 무거래를 구분한다', () async {
    final repo = SampleReport();
    final month = DateTime(2026, 12);
    final r = await repo.load(month);
    expect(
      (r.collections.paid, r.collections.refunded, r.collections.net),
      (2800000, 120000, 2680000),
    );
    expect(r.collectionDifference, -300000);
    final zip = ZipDecoder().decodeBytes(buildReportWorkbook(r), verify: true);
    final sheet = utf8.decode(
      zip.findFile('xl/worksheets/sheet1.xml')!.content,
    );
    expect(sheet, contains('계좌이체 결제'));
    expect(sheet, contains('<v>2680000</v>'));
    expect(sheet, contains('<v>-300000</v>'));
    expect(sheet, isNot(contains('receipt_id')));
    expect((await repo.load(DateTime(2026, 11))).collections.net, -120000);
    repo.missingPrice = true;
    expect((await repo.load(month)).collectionDifference, isNull);
    repo.empty = true;
    expect((await repo.load(month)).collections.net, 0);
  });

  Future<Capture> open(WidgetTester tester, SamplePayments repo) async {
    final app = Capture(tester, 'payments');
    await app.open(paymentData(repo));
    await app.tap('회원 결제 관리');
    return app;
  }

  testWidgets('연체 검색과 계좌이체 분납, 잔액 초과 거부, 완납 후 목록 갱신', (tester) async {
    final repo = SamplePayments();
    final app = await open(tester, repo);
    await app.tap('연체');
    expect(find.text('김도윤'), findsNothing);
    await tester.enterText(find.byType(TextField), '김');
    await app.settle();
    expect(find.text('조건에 맞는 회원이 없습니다.'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '서지');
    await app.settle();
    await app.tap('서지안');
    await app.tap('결제 기록');
    await app.tap('계좌이체');
    await tester.enterText(find.byType(TextFormField), '400,001');
    await app.tap('결제 저장');
    expect(find.text('미수 잔액을 초과했습니다.'), findsOneWidget);
    expect(repo.changes, isEmpty);
    await tester.enterText(find.byType(TextFormField), '150,000');
    await app.tap('결제 저장');
    expect(repo.changes.single.params, containsPair('p_method', 'transfer'));
    expect(repo.changes.single.params, containsPair('p_due', '2026-12-12'));
    expect(find.text('250,000원'), findsOneWidget);
    await app.tap('결제 기록');
    await app.tap('현금');
    await app.tap('잔액 250,000원 입력');
    await app.tap('결제 저장');
    expect(repo.changes.last.due, isNull);
    expect(find.text('결제 기록'), findsNothing);
    await app.back();
    expect(find.text('800,000원'), findsOneWidget);
    expect(find.text('서지안'), findsNothing);
  });

  testWidgets('미확인 계약의 청구 기준을 확인하고 예정일을 선택·지운다', (tester) async {
    final repo = SamplePayments();
    final app = await open(tester, repo);
    await app.tap('미확인');
    await app.tap('박재현');
    await app.tap('청구액·예정일');
    await app.tap('예정일  선택');
    await app.tap('선택');
    await app.tap('청구 확인');
    expect(repo.changes.first.params, containsPair('p_due', '2026-12-16'));
    expect(find.text('오늘 예정'), findsOneWidget);
    await app.tap('청구액·예정일');
    await tester.tap(find.byTooltip('예정일 지우기'));
    await app.tap('청구 확인');
    expect(repo.changes.last.due, isNull);
    expect(find.text('미수 · 예정일 미정'), findsOneWidget);
  });

  testWidgets('건별 환불은 미수액을 유지하고 전체 환불은 잔여 청구를 닫는다', (tester) async {
    final repo = SamplePayments();
    final app = await open(tester, repo);
    await app.tap('서지안');
    await app.tap('건별 환불');
    await tester.enterText(find.byType(TextFormField), '600001');
    await app.tap('환불 기록');
    expect(find.text('환불 가능액을 초과했습니다.'), findsOneWidget);
    await tester.enterText(find.byType(TextFormField), '200000');
    await app.tap('환불 기록');
    expect(repo.changes.single.entryId, 'original-a13d7b20');
    expect(find.text('순수납 400,000원'), findsOneWidget);
    expect(find.text('미수 400,000원'), findsOneWidget);
    await app.tap('계약 전체 환불');
    await app.tap('전체 환불 기록');
    expect(find.text('전체 환불'), findsOneWidget);
    expect(find.text('미수 0원'), findsOneWidget);
    expect(find.text('순수납 0원'), findsOneWidget);
    expect(find.text('청구액·예정일'), findsNothing);
    expect(find.text('기록 취소'), findsOneWidget);
  });

  testWidgets('통신 오류 때 최신본을 보여 주고 오입력은 이력을 남겨 취소한다', (tester) async {
    final repo = SamplePayments()..offline = true;
    final app = await open(tester, repo);
    await app.tap('서지안');
    await app.tap('기록 취소');
    await app.tap('기록 취소 확인');
    expect(find.textContaining('통신이 끊겼습니다'), findsOneWidget);
    expect(find.text('순수납 600,000원'), findsOneWidget);
    repo.offline = false;
    await app.tap('기록 취소');
    await app.tap('기록 취소 확인');
    expect(repo.changes.last.params, containsPair('p_action', 'void'));
    expect(find.text('카드 결제 · 기록 취소'), findsOneWidget);
    expect(find.text('미수 1,000,000원'), findsOneWidget);
    expect(find.text('건별 환불'), findsNothing);
  });

  testWidgets('월별 리포트에서 수납 목록으로 이동하고 조회 실패 시 다시 불러온다', (tester) async {
    final repo = SamplePayments()..fail = true;
    final app = Capture(tester, 'payments');
    await app.open(paymentData(repo));
    await app.tap('월별 경영 리포트');
    await app.scrollTo('계약 매출과 실제 수납');
    expect(find.text('2,680,000원'), findsOneWidget);
    await app.tap('회원별 수납 확인');
    expect(find.text('수납 내역을 불러오지 못했습니다.'), findsOneWidget);
    repo.fail = false;
    await tester.tap(find.byTooltip('수납 새로고침'));
    await app.settle();
    expect(find.text('회원 5명'), findsOneWidget);
  });
}
