import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gyman/core/widgets/app_menu_grid.dart';
import 'package:gyman/core/widgets/app_shell_scaffold.dart';
import 'package:gyman/core/theme/app_theme.dart';
import 'package:gyman/domain/models/enums.dart';
import 'package:gyman/features/member/progress/member_progress_screen.dart';
import 'package:gyman/features/member/self_log/self_log_screen.dart';
import 'package:gyman/features/trainer/ai_review/ai_review_screen.dart';
import 'package:phosphor_icons/phosphor_icons.dart';

import 'review_test_support.dart';

// 아래로 밀린 트레이너 바로가기도 실제 터치 가능한 위치에서 검사한다.
Future<void> _showMenu(WidgetTester tester) async {
  await tester.scrollUntilVisible(
    find.byType(AppMenuGrid),
    200,
    scrollable: find.byType(Scrollable).first,
  );
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadReviewFonts);

  testWidgets('마지막 탭의 99+ 배지가 아이콘 중심과 화면 경계를 침범하지 않는다', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 640);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: MediaQuery(
          data: const MediaQueryData(textScaler: TextScaler.linear(1.4)),
          child: AppShellScaffold(
            tabs: [
              for (final label in ['홈', '일정', '기록', '채팅', '내 정보'])
                AppShellTab(
                  label: label,
                  icon: PhosphorIconsRegular.user,
                  selectedIcon: PhosphorIconsFill.user,
                  badgeCount: label == '내 정보' ? 120 : 0,
                ),
            ],
            currentIndex: 4,
            onTabSelected: (_) {},
            child: const SizedBox.shrink(),
          ),
        ),
      ),
    );
    final badge = tester.getRect(find.text('99+'));
    expect(
      badge.left,
      greaterThan(tester.getCenter(find.byIcon(PhosphorIconsFill.user)).dx),
    );
    final badgeBox = find
        .ancestor(of: find.text('99+'), matching: find.byType(Container))
        .first;
    expect(tester.getRect(badgeBox).right, lessThanOrEqualTo(320));
    expect(find.bySemanticsLabel(RegExp('120건')), findsOneWidget);
  });

  testWidgets('기록장은 셀프 기록 목록을 열고 그래프는 변화 추이를 연다', (tester) async {
    await openReviewApp(tester, UserRole.member);
    final notebook = find.byIcon(PhosphorIconsDuotone.notebook);
    final label = find.text('셀프 운동 기록');
    expect(
      tester.getCenter(notebook).dy,
      closeTo(tester.getCenter(label).dy, 1),
    );
    expect(tester.getSize(find.byType(AppMenuGrid)).height, 62);
    expect(find.byIcon(PhosphorIconsFill.house), findsOneWidget);
    await captureReview(tester, 'shortcuts_member');

    await tester.tap(notebook);
    await tester.pumpAndSettle();
    expect(find.byType(SelfLogScreen), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.tap(find.text('변화 추이'));
    await tester.pumpAndSettle();
    expect(find.byType(MemberProgressScreen), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.tap(find.text('내 정보'));
    await tester.pumpAndSettle();
    expect(find.byIcon(PhosphorIconsFill.user), findsOneWidget);
    expect(find.byIcon(PhosphorIconsRegular.house), findsOneWidget);
    expect(find.byType(PhosphorIcon), findsNWidgets(4));
    await captureReview(tester, 'shortcuts_profile');
  });

  testWidgets('폭 320에서 두 이름을 다 표시하도록 두 열 카드로 전환한다', (tester) async {
    await openReviewApp(tester, UserRole.member, width: 320);
    await _showMenu(tester);
    final icon = tester.getRect(find.byIcon(PhosphorIconsDuotone.notebook));
    final label = tester.getRect(find.text('셀프 운동 기록'));
    expect(icon.bottom, lessThan(label.top));
    expect(label.top, tester.getTopLeft(find.text('변화 추이')).dy);
    await captureReview(tester, 'shortcuts_card');
  });

  testWidgets('폭 320과 큰 글자에서 이름이 잘리지 않게 한 열로 배치한다', (tester) async {
    await openReviewApp(
      tester,
      UserRole.member,
      width: 320,
      scale: 1.4,
      dark: true,
    );
    await _showMenu(tester);
    final label = tester.getRect(find.text('셀프 운동 기록'));
    expect(label.bottom, lessThan(tester.getTopLeft(find.text('변화 추이')).dy));
    expect(
      tester.widget<Text>(find.text('셀프 운동 기록')).overflow,
      isNot(TextOverflow.ellipsis),
    );
    await captureReview(tester, 'shortcuts_large');
  });

  testWidgets('회원 선택은 수업 기록 시작을 열고 검수는 대기 0건에도 한 줄을 쓴다', (tester) async {
    await openReviewApp(tester, UserRole.trainer);
    expect(find.byIcon(PhosphorIconsRegular.notePencil), findsWidgets);
    expect(find.byIcon(PhosphorIconsRegular.calendarCheck), findsOneWidget);
    await captureReview(tester, 'shortcuts_trainer');
    await tester.tap(find.byIcon(PhosphorIconsRegular.userList));
    await tester.pumpAndSettle();
    expect(find.text('수업 기록 시작'), findsOneWidget);
    Navigator.pop(tester.element(find.text('수업 기록 시작')));
    await tester.pumpAndSettle();

    await _showMenu(tester);
    expect(find.text('관리자 대시보드'), findsNothing);
    expect(find.text('AI 검수'), findsOneWidget);
    final tile = find.descendant(
      of: find.byType(AppMenuGrid),
      matching: find.byType(InkWell),
    );
    expect(tester.getSize(tile).width, 390 - 2 * 16);
    await captureReview(tester, 'shortcuts_single');
    await tester.tap(find.text('AI 검수'));
    await tester.pumpAndSettle();
    expect(find.byType(AiReviewScreen), findsOneWidget);
  });

  testWidgets('관리 권한이 있으면 검수와 대시보드를 함께 표시하고 큰 배지를 줄인다', (tester) async {
    await openReviewApp(
      tester,
      UserRole.trainer,
      isAdmin: true,
      pendingReviews: 120,
    );
    await _showMenu(tester);
    expect(find.text('관리자 대시보드'), findsOneWidget);
    expect(
      find.byIcon(PhosphorIconsRegular.fileMagnifyingGlass),
      findsOneWidget,
    );
    expect(
      find.byIcon(PhosphorIconsDuotone.fileMagnifyingGlass),
      findsOneWidget,
    );
    expect(find.text('99+'), findsNWidgets(2));
    await captureReview(tester, 'shortcuts_admin');
  });

  testWidgets('좁은 화면에서 큰 글자와 검수 건수가 관리자 메뉴를 가리지 않는다', (tester) async {
    await openReviewApp(
      tester,
      UserRole.trainer,
      width: 320,
      scale: 1.4,
      isAdmin: true,
      pendingReviews: 120,
      dark: true,
    );
    await _showMenu(tester);
    final grid = find.byType(AppMenuGrid);
    final label = find.descendant(of: grid, matching: find.text('AI 검수'));
    final badge = find.descendant(of: grid, matching: find.text('99+'));
    expect(tester.getRect(label).right, lessThan(tester.getRect(badge).left));
    expect(
      tester.getRect(badge).bottom,
      lessThan(tester.getRect(find.text('관리자 대시보드')).top),
    );
    expect(tester.takeException(), isNull);
  });
}
