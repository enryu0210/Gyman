import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gyman/core/theme/app_theme.dart';
import 'package:gyman/core/router/app_router.dart';
import 'package:gyman/domain/models/enums.dart';
import 'package:gyman/domain/today_schedule.dart';
import 'package:gyman/features/member/booking/request_booking_dialog.dart';
import 'package:gyman/features/member/home/member_home_screen.dart';
import 'package:gyman/features/member/progress/member_progress_screen.dart';
import 'package:gyman/features/trainer/booking/booking_screen.dart';
import 'package:gyman/features/trainer/booking/working_hours_screen.dart';
import 'package:gyman/features/trainer/home/trainer_home_screen.dart';
import 'package:gyman/features/trainer/home/trainer_today_providers.dart';
import 'package:gyman/features/trainer/session_log/previous_workout.dart';
import 'package:gyman/features/trainer/session_log/session_log_screen.dart';

import 'redesign_samples.dart';

const _frame = Key('화면 검증');
const _export = bool.fromEnvironment('EXPORT_REVIEW');

Future<void> _open(
  WidgetTester tester,
  Widget screen, {
  bool dark = false,
  bool compact = false,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = compact
      ? const Size(320, 640)
      : const Size(390, 844);
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: samples(),
      child: RepaintBoundary(
        key: _frame,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: dark ? AppTheme.dark : AppTheme.light,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(compact ? 1.4 : 1)),
            child: child!,
          ),
          // 신청과 근무표는 실제 진입처럼 이전 화면 위에 쌓아 닫기 버튼까지 확인한다.
          initialRoute:
              screen is RequestBookingScreen || screen is WorkingHoursScreen
              ? '/form'
              : '/',
          routes: {
            '/': (_) =>
                screen is RequestBookingScreen || screen is WorkingHoursScreen
                ? const Scaffold()
                : screen,
            '/form': (_) => screen,
          },
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

// 비교용 이미지는 명시적으로 요청한 경우에만 빌드 디렉터리에 출력한다.
Future<void> _capture(WidgetTester tester, String name) async {
  if (!_export) return;
  final boundary = tester.renderObject<RenderRepaintBoundary>(
    find.byKey(_frame),
  );
  await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: 1.4);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    await Directory('build/review').create(recursive: true);
    await File(
      'build/review/$name.png',
    ).writeAsBytes(data!.buffer.asUint8List());
  });
}

/// 화면을 직접 여는 테스트와 별개로, 실제 역할별 라우터와 하단 탭을 통과한다.
Future<void> _openApp(WidgetTester tester, UserRole role) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(390, 844);
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: samples(role: role),
      child: Consumer(
        builder: (_, ref, _) => RepaintBoundary(
          key: _frame,
          child: MaterialApp.router(
            debugShowCheckedModeBanner: false,
            theme: AppTheme.light,
            routerConfig: ref.watch(appRouterProvider),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    // 테스트 기본 글꼴은 글자마다 폭이 같아 실제 휴대폰의 한글 줄바꿈을 확인할 수 없다.
    for (final entry in {
      'Pretendard': 'assets/fonts/PretendardVariable.ttf',
      'MaterialIcons': 'fonts/MaterialIcons-Regular.otf',
    }.entries) {
      await (FontLoader(
        entry.key,
      )..addFont(rootBundle.load(entry.value))).load();
    }
  });

  test('서버 수업 시각은 표시한 시작과 종료 분에 맞추어 상태가 바뀐다', () {
    final row = sampleBooking('테스트', 14, SessionStatus.scheduled);
    TodaySessionState state(int minute) => trainerDayView(
      [row],
      sampleNow,
      DateTime(2026, 12, 16, 14, minute),
    ).items.single.state;
    expect(state(-1), TodaySessionState.upcoming);
    expect(state(0), TodaySessionState.inProgress);
    expect(state(49), TodaySessionState.inProgress);
    expect(state(50), TodaySessionState.awaitingRecord);
  });

  test('현재 기록·나중 수업·중복 종목명은 비교에서 제외한다', () {
    final editing = sampleRecord(16, 9);
    final previous = previousWorkout(
      [sampleRecord(17, 12), editing, sampleRecord(10, 8)],
      before: sampleNow,
      editingId: editing.session.id,
    );
    final exercises = previous!.record!.exercises;
    expect(exercises.single.sets.last.reps, 8);
    expect(
      previousSets(
        previous: exercises,
        currentNames: ['백 스쿼트', '백 스쿼트'],
        name: '백 스쿼트',
      ),
      isEmpty,
    );
    expect(
      previousSets(
        previous: [...exercises, ...exercises],
        currentNames: ['백 스쿼트'],
        name: '백 스쿼트',
      ),
      isEmpty,
    );
    expect(
      previousSets(previous: exercises, currentNames: ['스쿼트'], name: '스쿼트'),
      isEmpty,
    );
  });

  testWidgets('시간을 고르면 하단에서 종료 시각을 확인하고 주를 바꾸면 선택이 풀린다', (tester) async {
    await _open(tester, const RequestBookingScreen());
    await tester.tap(find.text('15:50'));
    await tester.pumpAndSettle();
    expect(find.text('16:00').hitTestable(), findsOneWidget);
    expect(find.text('15:50~16:40'), findsOneWidget);
    expect(find.text('12월 17일 (목)'), findsOneWidget);
    await tester.tap(find.byTooltip('다음 주'));
    await tester.pumpAndSettle();
    expect(find.text('15:50~16:40'), findsNothing);
    expect(
      tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
      isNull,
    );
  });

  testWidgets('선택일에서 대기 중복 없이 간격·상태를 보고 다른 날짜의 요청도 확인한다', (tester) async {
    await _open(tester, const BookingScreen());
    expect(find.text('기록 대기'), findsOneWidget);
    expect(find.text('수업 사이 70분'), findsOneWidget);
    expect(find.text('김다은'), findsOneWidget);
    expect(find.text('박민우'), findsNothing);
    await tester.tap(find.text('전체 승인 대기 2건'));
    await tester.pumpAndSettle();
    expect(find.text('박민우'), findsOneWidget);
    Navigator.pop(tester.element(find.text('박민우')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('17'));
    await tester.pumpAndSettle();
    expect(find.text('박민우'), findsOneWidget);
    expect(find.text('김다은'), findsNothing);
    await tester.tap(find.text('주간 보기'));
    await tester.pumpAndSettle();
    expect(find.text('김다은'), findsOneWidget);
    expect(find.text('박민우'), findsOneWidget);
  });

  testWidgets('직전 세트가 보여도 현재 무게와 반복은 변경되지 않는다', (tester) async {
    await _open(
      tester,
      const SessionLogScreen(memberId: 'member', sessionId: '이서윤-16-14'),
      dark: true,
    );
    expect(find.text('직전 45kg × 8회'), findsOneWidget);
    expect(find.text('9'), findsOneWidget);
    await _capture(tester, 'sets');
    await tester.enterText(find.byType(TextField).first, '벤치프레스');
    await tester.pumpAndSettle();
    expect(find.text('직전 45kg × 8회'), findsNothing);
    expect(find.text('9'), findsOneWidget);
  });

  testWidgets('회원은 홈부터 기록과 변화 추이로 이동한 뒤 밝은 홈으로 복귀한다', (tester) async {
    await _openApp(tester, UserRole.member);
    expect(find.text('16:00 PT'), findsOneWidget);
    await _capture(tester, 'member');
    await tester.tap(find.text('기록'));
    await tester.pumpAndSettle();
    expect(
      Theme.of(tester.element(find.text('운동 기록'))).brightness,
      Brightness.dark,
    );
    await tester.tap(find.byTooltip('변화 추이'));
    await tester.pumpAndSettle();
    expect(
      Theme.of(tester.element(find.text('변화 추이'))).brightness,
      Brightness.dark,
    );
    await _capture(tester, 'progress');
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.tap(find.text('홈'));
    await tester.pumpAndSettle();
    expect(
      Theme.of(tester.element(find.text('16:00 PT'))).brightness,
      Brightness.light,
    );
    await tester.tap(find.text('예약 내역'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('새 예약 신청'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('15:50'));
    await tester.pumpAndSettle();
    await _capture(tester, 'request');
  });

  testWidgets('트레이너 홈에서 같은 날짜의 일정으로 이동한다', (tester) async {
    await _openApp(tester, UserRole.trainer);
    expect(find.text('이서윤님 수업 기록'), findsOneWidget);
    expect(find.text('미작성'), findsOneWidget);
    await _capture(tester, 'trainer');
    await tester.tap(find.text('일정'));
    await tester.pumpAndSettle();
    expect(find.text('기록 대기'), findsOneWidget);
    await _capture(tester, 'calendar');
    await tester.tap(find.text('근무 시간'));
    await tester.pumpAndSettle();
    await _capture(tester, 'hours');
  });

  testWidgets('전체 승인 대기에서 다른 날짜를 선택하면 해당 회원의 신청을 검토한다', (tester) async {
    await _openApp(tester, UserRole.trainer);
    await tester.tap(find.text('예약 승인'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('박민우'));
    await tester.pumpAndSettle();
    expect(find.textContaining('박민우'), findsOneWidget);
    expect(find.textContaining('20:00~20:50'), findsOneWidget);
  });

  testWidgets('빈 주로 넘어가도 전체 신청을 유지하고 오늘로 복귀한다', (tester) async {
    await _open(tester, const BookingScreen());
    await tester.tap(find.byTooltip('다음 주'));
    await tester.pumpAndSettle();
    expect(find.text('등록된 수업이 없습니다'), findsOneWidget);
    expect(find.text('전체 승인 대기 2건'), findsOneWidget);
    await tester.tap(find.text('오늘'));
    await tester.pumpAndSettle();
    expect(find.text('이서윤'), findsOneWidget);
  });

  testWidgets('작은 화면에서 키보드가 나타나도 시간과 메모가 유지된다', (tester) async {
    await _open(tester, const RequestBookingScreen(), compact: true);
    await tester.ensureVisible(find.text('15:50'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('15:50'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '예약 메모');
    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    await tester.pumpAndSettle();
    expect(find.text('예약 메모'), findsOneWidget);
    expect(find.text('15:50~16:40'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  const screens = <String, Widget>{
    'hours': WorkingHoursScreen(),
    'member': MemberHomeScreen(),
    'trainer': TrainerHomeScreen(),
    'progress': MemberProgressScreen(),
    'calendar': BookingScreen(),
    'request': RequestBookingScreen(),
    'sets': SessionLogScreen(memberId: 'member', sessionId: '이서윤-16-14'),
  };
  for (final MapEntry(key: name, value: screen) in screens.entries) {
    if (['calendar', 'request'].contains(name)) {
      testWidgets('$name 다크 모드에서도 선택과 승인 상태를 표시한다', (tester) async {
        await _open(tester, screen, dark: true);
        if (name == 'request') {
          await tester.tap(find.text('15:50'));
          await tester.pumpAndSettle();
          expect(find.text('15:50~16:40'), findsOneWidget);
        } else {
          expect(find.text('전체 승인 대기 2건'), findsOneWidget);
        }
        await _capture(tester, '${name}_dark');
      });
    }
    testWidgets('$name 화면은 폭 320과 큰 글자에서도 표시된다', (tester) async {
      await _open(tester, screen, dark: true, compact: true);
      expect(tester.takeException(), isNull);
    });
  }
}
