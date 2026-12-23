import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gyman/features/settlements/appeal_repository.dart';

import 'gallery/appeal_data.dart';
import 'gallery/capture.dart';

void main() {
  Future<Capture> open(WidgetTester tester, SampleAppeals repo) async {
    final app = Capture(tester, '');
    await app.open(personalData(repo));
    await app.route('/settings');
    await app.tap('내 정산 내역');
    return app;
  }

  testWidgets('본인 확정액과 계산 근거 확인 후 판매 건을 선택해 이의를 제기한다', (tester) async {
    final repo = SampleAppeals();
    final app = await open(tester, repo);
    expect(find.text('319,000원'), findsOneWidget);
    expect(find.text('109,000원'), findsOneWidget);
    expect(find.text('210,000원'), findsOneWidget);
    expect(find.textContaining('김도윤'), findsNothing);
    await tester.tap(find.text('이의 제기').first);
    await app.settle();
    await tester.enterText(find.byType(TextField), '   ');
    await app.tap('이의 접수');
    expect(repo.reason, isNull);
    await tester.enterText(find.byType(TextField), '  $sampleReason  ');
    await app.tap('이의 접수');
    expect(
      (repo.submitted, repo.itemIndex, repo.reason),
      ('current', 0, sampleReason),
    );
    expect(find.text('월 정산 이의 제기'), findsNothing);
    await app.tap('이의 내역 1');
    expect(find.text('답변 대기'), findsOneWidget);
    repo.reply = sampleAnswer;
    await tester.tap(find.byTooltip('정산 새로고침'));
    await app.settle();
    expect(find.text(sampleAnswer), findsOneWidget);
    expect(find.text('월 정산 이의 제기'), findsOneWidget);
  });

  testWidgets('작은 화면에서도 월을 바꾸고 실적 0원인 달의 누락을 접수한다', (tester) async {
    final repo = SampleAppeals();
    final app = await open(tester, repo);
    tester.view.physicalSize = const Size(320, 630);
    await app.settle();
    await tester.tap(find.byType(DropdownButton<DateTime>));
    await app.settle();
    await app.tap('2026년 11월');
    expect(repo.months.last, DateTime(2026, 11));
    expect(find.text('0원'), findsNWidgets(3));
    await app.tap('월 정산 이의 제기');
    await tester.enterText(find.byType(TextField), '11월 30일 수업이 빠졌습니다.');
    await app.tap('이의 접수');
    expect((repo.submitted, repo.itemIndex), ('old', null));
  });

  testWidgets('조회 실패 후 재시도와 확정 전 빈 상태를 구분한다', (tester) async {
    final repo = SampleAppeals()..fail = true;
    final app = await open(tester, repo);
    repo
      ..fail = false
      ..empty = true;
    await app.tap('다시 시도');
    expect(find.textContaining('아직 확정된'), findsOneWidget);
    expect(find.text('월 정산 이의 제기'), findsNothing);
  });

  testWidgets('확정 취소 후에는 이전 이력만 남고 재접수는 불가능하다', (tester) async {
    final repo = SampleAppeals()
      ..reason = sampleReason
      ..reply = sampleAnswer
      ..withdrawn = true;
    await open(tester, repo);
    expect(find.textContaining('이전 확정본'), findsOneWidget);
    expect(find.text(sampleAnswer), findsOneWidget);
    expect(find.text('319,000원'), findsNothing);
    expect(find.text('월 정산 이의 제기'), findsNothing);
  });

  testWidgets('접수 응답만 끊긴 경우 재전송 대신 접수 상태를 다시 확인한다', (tester) async {
    final repo = SampleAppeals()..loseResponse = true;
    final app = await open(tester, repo);
    await app.tap('월 정산 이의 제기');
    await tester.enterText(find.byType(TextField), sampleReason);
    await app.tap('이의 접수');
    await app.tap('목록 다시 확인');
    expect(find.text('이의 내역 1'), findsOneWidget);
    expect(find.text('월 정산 이의 제기'), findsNothing);
  });

  testWidgets('계정 전환 시 이전 트레이너의 금액과 작성 중이던 내용을 숨긴다', (tester) async {
    final owner = StateProvider<String?>((ref) => 'tester');
    final app = Capture(tester, '');
    await app.open([
      ...personalData(SampleAppeals()),
      statementOwnerProvider.overrideWith((ref) => ref.watch(owner)),
    ]);
    await app.route('/trainer/settlements');
    await app.tap('월 정산 이의 제기');
    await tester.enterText(find.byType(TextField), sampleReason);
    final scope = ProviderScope.containerOf(
      tester.element(find.byType(TextField)),
      listen: false,
    );
    scope.read(owner.notifier).state = null;
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('로그인 계정이 변경되었습니다.'), findsOneWidget);
    expect(find.text('319,000원', skipOffstage: false), findsNothing);
    expect(find.text(sampleReason, skipOffstage: false), findsNothing);
  });

  testWidgets('관리자가 해당 월을 확인하고 답변하면 대기 건수와 완료 목록이 갱신된다', (tester) async {
    final repo = SampleAppeals()
      ..reason = sampleReason
      ..itemIndex = 0;
    final app = Capture(tester, '');
    await app.open(inboxData(repo));
    expect(find.text('답변 대기 1건'), findsOneWidget);
    await app.tap('정산 이의 제기함');
    await app.tap('해당 월 정산 보기');
    expect(repo.center.months.last, DateTime(2026, 12));
    await app.back();
    await app.tap('답변 작성');
    await tester.enterText(find.byType(TextField), sampleAnswer);
    await app.tap('답변 등록');
    expect(repo.reply, sampleAnswer);
    expect(find.text('답변 대기 0'), findsOneWidget);
    await app.tap('답변 완료 1');
    expect(find.text(sampleAnswer), findsOneWidget);
    expect(find.text('답변 작성'), findsNothing);
    await app.back();
    expect(find.text('답변 대기 0건'), findsOneWidget);
  });
}
