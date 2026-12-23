import 'dart:convert';

import 'package:archive/archive.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gyman/core/util/date_format_ko.dart';
import 'package:gyman/features/admin/payments/recovery_queue.dart';
import 'package:gyman/features/admin/reports/monthly_report.dart';
import 'package:gyman/features/admin/reports/report_workbook.dart';

import 'gallery/capture.dart';
import 'gallery/monthly_report_data.dart';
import 'gallery/payment_data.dart';

void main() {
  test('당일과 7일 이내 예정, 연체 구간 경계, 미정·미확인·완납을 구분한다', () async {
    final repo = SamplePayments();
    final today = DateTime(2026, 12, 16);
    for (final (days, expected) in [
      (-8, null),
      (-7, RecoveryFilter.soon),
      (0, RecoveryFilter.soon),
      (1, RecoveryFilter.week),
      (7, RecoveryFilter.week),
      (8, RecoveryFilter.month),
      (30, RecoveryFilter.month),
      (31, RecoveryFilter.long),
    ]) {
      repo.rows.first['due'] = formatKoreanDate(
        DateTime(today.year, today.month, today.day - days),
      );
      final queue = RecoveryQueue(await repo.load(null));
      expect(queue.items.length, 3);
      final item = queue.items.firstWhere((e) => e.member.id == 'one');
      expect(item.days, days);
      expect(item.needsContact, days >= 0);
      expect(
        [
          RecoveryFilter.week,
          RecoveryFilter.month,
          RecoveryFilter.long,
          RecoveryFilter.soon,
        ].where(item.matches),
        expected == null ? isEmpty : equals([expected]),
      );
    }
    repo.rows.first['due'] = null;
    final item = RecoveryQueue(
      await repo.load(null),
    ).items.firstWhere((e) => e.member.id == 'one');
    expect(item.dueLabel, '예정일 미정');
    expect(item.needsContact, isFalse);
  });

  test('복수 계약의 연락 중복을 줄이고 재연락일과 납부 약속을 구분한다', () async {
    final repo = SamplePayments()..seedContacts();
    repo.rows[1]['member'] = 'one';
    repo.rows[1]['name'] = '서지안';
    final queue = RecoveryQueue(await repo.load(null));
    expect(queue.count(RecoveryFilter.all), 2);
    expect(queue.count(RecoveryFilter.broken), 1);
    expect(queue.count(RecoveryFilter.action), 1);
    expect(queue.groups(RecoveryFilter.all, '서지').single.length, 2);
    expect(
      queue
          .groups(RecoveryFilter.missed, '서지')
          .single
          .single
          .contract
          .outstanding,
      300000,
    );
    expect(queue.items.first.last!.note, isEmpty);
    final contact = repo.contacts['a13d7b20']!.first;
    contact['date'] = '2026-12-16';
    contact['follow_up'] = null;
    contact['promised'] = '2026-12-16';
    repo.contacts.clear();
    repo.contacts['a13d7b20'] = [contact];
    final after = RecoveryQueue(await repo.load(null));
    expect(after.count(RecoveryFilter.action), 0);
    expect(after.count(RecoveryFilter.broken), 0);
    contact['follow_up'] = '2026-12-16';
    expect(
      RecoveryQueue(await repo.load(null)).count(RecoveryFilter.action),
      1,
    );
  });

  test('당월 회수율과 엑셀을 대조하고 무대상과 회수액 0원을 구분한다', () async {
    final repo = SampleReport();
    final r = await repo.load(DateTime(2026, 12));
    expect(r.recovery.target, 1200000);
    expect(r.recovery.label, '62.5%');
    expect((await repo.load(DateTime(2026, 11))).recovery.label, '대상 없음');
    final sample = jsonDecode(r.revision)['recovery'];
    sample['recovered'] = 0;
    expect(MonthlyRecovery.fromJson(sample).label, '0.0%');
    sample['recovered'] = 1200001;
    expect(() => MonthlyRecovery.fromJson(sample), throwsFormatException);
    final zip = ZipDecoder().decodeBytes(buildReportWorkbook(r), verify: true);
    final sheet = utf8.decode(
      zip.findFile('xl/worksheets/sheet1.xml')!.content,
    );
    expect(sheet, contains('미수금 회수율'));
    expect(sheet, contains('<v>0.625</v>'));
    expect(sheet, contains('<v>750000</v>'));
    expect(sheet, isNot(contains('상담 내용')));
  });

  Future<Capture> open(WidgetTester tester, SamplePayments repo) async {
    final app = Capture(tester, 'recovery');
    await app.open(paymentData(repo));
    await app.tap('미수금 회수 관리');
    return app;
  }

  testWidgets('검색과 약속 경과 필터를 적용하고 약속·재연락 일정 저장 후 취소한다', (tester) async {
    final repo = SamplePayments()..seedContacts();
    final app = await open(tester, repo);
    await tester.enterText(find.byType(TextField), '서지');
    await app.settle();
    await app.tap('약속 경과');
    expect(find.text('해당 미수금 400,000원'), findsOneWidget);
    expect(find.text('김도윤'), findsNothing);
    await app.tap('서지안');
    await app.tap('연락 기록 추가');
    await app.tap('납부 약속일  2026-12-15');
    await app.tap('선택');
    await app.tap('다음 연락일  선택');
    await app.tap('선택');
    await tester.enterText(find.byType(TextField).last, '  오늘 입금 예정  ');
    await app.tap('연락 저장');
    final params = repo.contactChanges.single.params;
    expect(params['p_promised'], '2026-12-16');
    expect(params['p_follow_up'], '2026-12-16');
    expect(params['p_note'], '오늘 입금 예정');
    expect(find.text('다음 결제일  2026-12-12'), findsOneWidget);
    expect(find.text('미수 400,000원'), findsOneWidget);
    await app.tap('이전 연락 2건');
    expect(find.text('결제일 안내 후 답변 대기'), findsOneWidget);
    await app.tap('최근 연락 취소');
    await app.tap('연락 취소 확인');
    expect(repo.contactChanges.last.params['p_action'], 'void');
    expect(find.text('납부 약속일  2026-12-15'), findsOneWidget);
    expect(repo.changes, isEmpty);
    await app.back();
    expect(find.text('약속 경과  2026-12-15'), findsOneWidget);
  });

  testWidgets('부재중에는 이전 약속을 유지하고 완납하면 연락 대상에서 제외한다', (tester) async {
    final repo = SamplePayments()..seedContacts();
    final app = await open(tester, repo);
    await app.tap('연체 1~7일');
    await app.tap('연체 4일');
    await app.tap('연락 기록 추가');
    await app.tap('부재·미응답');
    expect(find.text('납부 약속일 2026-12-15 유지'), findsOneWidget);
    await app.tap('연락 저장');
    expect(repo.contactChanges.single.params['p_promised'], '2026-12-15');
    await app.tap('결제 기록');
    await app.tap('잔액 400,000원 입력');
    await app.tap('결제 저장');
    expect(find.text('연락 기록 추가'), findsNothing);
    expect(find.text('이전 연락 2건'), findsOneWidget);
    await app.back();
    expect(find.text('서지안'), findsNothing);
    expect(find.text('조건에 맞는 회원이 없습니다.'), findsOneWidget);
  });

  testWidgets('복수 계약 중 연체 구간에서 선택한 계약을 먼저 연다', (tester) async {
    final repo = SamplePayments();
    repo.rows[2]['base'] = 700000;
    repo.rows[2]['due'] = '2026-11-01';
    repo.rows[2]['price'] = 700000;
    final app = await open(tester, repo);
    await app.tap('31일 이상');
    expect(find.text('해당 미수금 100,000원'), findsOneWidget);
    await app.tap('김도윤');
    // 목록은 화면에 닿는 카드부터 생성하므로 첫 화면을 확인한 뒤 다음 계약으로 내린다.
    expect(find.text('PT 10회').hitTestable(), findsOneWidget);
    expect(find.text('PT 20회').hitTestable(), findsNothing);
    await app.scrollTo('PT 20회');
    expect(find.text('PT 20회').hitTestable(), findsOneWidget);
  });

  testWidgets('월별 리포트에서 현재 미수금으로 이동하고 통신 오류 시 원본을 다시 불러온다', (tester) async {
    final repo = SamplePayments()..offline = true;
    final app = Capture(tester, 'recovery');
    await app.open(paymentData(repo));
    await app.tap('월별 경영 리포트');
    await app.scrollTo('미수금 회수율');
    expect(find.text('62.5%'), findsOneWidget);
    await app.tap('현재 미수금 회수 관리');
    await app.tap('서지안');
    await app.tap('연락 기록 추가');
    await app.tap('연락 저장');
    expect(find.textContaining('통신이 끊겼습니다'), findsOneWidget);
    expect(find.text('아직 연락 기록이 없습니다.'), findsOneWidget);
    expect(repo.contacts, isEmpty);
  });
}
