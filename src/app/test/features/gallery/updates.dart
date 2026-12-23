import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gyman/domain/models/enums.dart';
import 'package:gyman/features/admin/handover/handover_providers.dart';
import 'package:gyman/features/admin/handover/handover_repository.dart';

import '../redesign_samples.dart';
import 'capture.dart';
import 'role_data.dart';
import 'trainer_data.dart';

// 인수인계 확인창까지 열어도 실제 담당자를 바꿀 수 없도록 조회만 지원한다.
class _HandoverSamples extends Fake implements HandoverRepository {
  @override
  Future<HandoverOverview> load() async => HandoverOverview.fromJson({
    'trainers': [
      {'id': 'a', 'name': '한지우'},
      {'id': 'b', 'name': '강현우'},
    ],
    'members': [
      for (final (index, person) in people.indexed)
        {
          'id': person.id,
          'name': person.name,
          'trainer_id': index.isEven ? 'a' : 'b',
          'trainer': index.isEven ? '한지우' : '강현우',
          'contracts': 1,
          'remaining': 2 + index * 3,
          'bookings': index % 3 + 1,
          'mixed': false,
          'linked': person.userId != null,
          'revision': 'sample',
        },
    ],
    'history': [
      for (final i in [1, 2, 3])
        {
          'name': people[i].name,
          'previous': i.isEven ? '강현우' : '한지우',
          'next': i.isEven ? '한지우' : '강현우',
          'actor': '센터 관리자',
          'created_at': galleryNow
              .subtract(Duration(days: i * 2))
              .toIso8601String(),
          'contracts': 1,
          'remaining': 5 + i * 3,
          'bookings': 2,
        },
    ],
  });
}

// 문단 앞의 다른 문구가 바뀌어도 지정한 제목부터 보이도록 실제 앱의 줄 위치로 이동한다.
Future<void> _section(Capture app, String title, String name) async {
  final field = app.tester.state<EditableTextState>(find.byType(EditableText));
  final offset = field.widget.controller.text.indexOf(title);
  expect(offset, greaterThanOrEqualTo(0));
  final render = field.renderEditable;
  final caret = render.getLocalRectForCaret(TextPosition(offset: offset));
  final y = render.localToGlobal(caret.topLeft).dy;
  final list = app.tester.state<ScrollableState>(find.byType(Scrollable).first);
  list.position.jumpTo(list.position.pixels + y - 82);
  await app.shot(name);
}

void captureUpdates() {
  testWidgets('계정 · 건강정보 동의와 AI 기록 보관 안내', (tester) async {
    final app = Capture(tester, '01-access');
    await app.open(accessData());
    await app.route('/legal/privacy');
    await _section(app, '3. 민감정보의 처리', '06b-health-policy');
    await _section(app, '(4) 항목별 보유 기간', '06c-ai-retention');
  });

  testWidgets('트레이너 · 휴게 시간과 날짜별 휴무', (tester) async {
    final app = Capture(tester, '02-trainer');
    await app.open([
      ...samples(role: UserRole.trainer, clock: galleryNow),
      ...trainerData(),
    ]);
    await app.route('/settings');
    await app.tap('근무 시간');
    await app.tap('월요일');
    await app.tap('휴게 시간');
    await app.shot('21b-rest');
  });
  testWidgets('트레이너 · 휴무 목록과 전날 자동 안내', (tester) async {
    final app = Capture(tester, '02-trainer');
    await app.open([
      ...samples(role: UserRole.trainer, clock: galleryNow),
      ...trainerData(),
    ]);
    await app.route('/settings');
    await app.tap('날짜별 휴무');
    await app.shot('22-days-off');
    await app.back();
    await app.back();
    await app.route('/trainer/ai-review');
    await app.tap('서지호');
    await app.shot('18b-reminder');
  });
  testWidgets('트레이너 · 동의 전 입력 제한', (tester) async {
    final app = Capture(tester, '02-trainer');
    await app.open([
      ...samples(role: UserRole.trainer, clock: galleryNow),
      ...trainerData(healthAllowed: false),
    ]);
    await app.route('/trainer/members/member');
    expect(find.text('건강정보 동의가 필요합니다.'), findsOneWidget);
    await app.shot('11b-no-consent');
  });

  testWidgets('회원 · 공개한 체형 설명', (tester) async {
    final app = Capture(tester, '03-member');
    await app.open(memberData());
    const title = '트레이너가 공유한 체형 설명';
    await app.scrollTo(title);
    await app.tap(title);
    expect(find.textContaining('양발에 체중이'), findsOneWidget);
    await app.shot('01c-condition');
  });
  testWidgets('회원 · 동의 상태, 철회와 탈퇴 안내', (tester) async {
    final app = Capture(tester, '03-member');
    await app.open(memberData());
    await app.route('/settings');
    await app.scrollTo('회원 탈퇴');
    // 설정 화면 전체가 정상이어도 동의 항목만 조회에 실패할 수 있다.
    expect(find.textContaining('동의함 · '), findsOneWidget);
    await app.shot('14c-consent');
    await app.tap('철회');
    await app.shot('14d-withdraw');
    await app.tap('취소');
    await app.tap('회원 탈퇴');
    await app.shot('16-delete');
  });
  testWidgets('회원 · 철회 후 다시 동의', (tester) async {
    final app = Capture(tester, '03-member');
    await app.open(memberData(withdrawn: true));
    await app.route('/settings');
    await app.scrollTo('회원 탈퇴');
    expect(find.textContaining('철회함 · '), findsOneWidget);
    await app.shot('14e-withdrawn');
    await app.tap('재동의');
    await app.shot('14f-reconsent');
  });
  testWidgets('관리자 · 회원 인수인계와 변경 이력', (tester) async {
    final app = Capture(tester, '04-admin');
    await app.open([
      ...adminData(),
      handoverRepositoryProvider.overrideWithValue(_HandoverSamples()),
    ]);
    await app.route('/admin/handovers');
    await app.shot('04-handovers');
    await app.tap('이서윤');
    await tester.tap(find.byType(DropdownButton<HandoverTrainer>));
    await app.settle();
    await app.tap('강현우');
    expect(find.text('한지우 → 강현우'), findsOneWidget);
    await app.shot('05-transfer');
    await app.tap('취소');
    await app.tap('변경 이력');
    await app.shot('06-history');
  });
  testWidgets('서비스 운영자 · 전체 문의와 탈퇴 사유', (tester) async {
    final app = Capture(tester, '05-operator');
    await app.open(adminData(operator: true));
    if (find.text('전체 문의함').evaluate().isEmpty) {
      await app.route('/admin/support');
    }
    expect(find.text('전체 문의함'), findsOneWidget);
    await app.shot('01-inbox');
    await tester.tap(find.byTooltip('탈퇴 사유'));
    await app.shot('02-reasons');
  });
}
