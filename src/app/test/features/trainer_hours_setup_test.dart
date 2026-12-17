import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gyman/core/widgets/app_shell_scaffold.dart';
import 'package:gyman/domain/booking_hours.dart';
import 'package:gyman/domain/models/enums.dart';
import 'package:gyman/features/auth/auth_providers.dart';
import 'package:gyman/features/auth/role_repository.dart';
import 'package:gyman/features/trainer/booking/trainer_hours_setup.dart';
import 'package:gyman/features/trainer/booking/working_hours_repository.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show User;

import 'review_test_support.dart';

class _Hours extends Fake implements WorkingHoursRepository {
  List<WorkingHours?>? week;
  bool failLoad = false;
  bool failSave = false;
  final closedDates = <DateTime>[];

  @override
  Future<List<DateTime>> loadDaysOff() async => List.of(closedDates);

  @override
  Future<void> setDayOff(DateTime date, {required bool closed}) async {
    if (failSave) throw StateError('저장 실패');
    if (closed) {
      closedDates.add(date);
    } else {
      closedDates.remove(date);
    }
  }

  int loads = 0;
  int saves = 0;
  Completer<void>? delaySave;

  @override
  Future<List<WorkingHours?>?> loadWeek() async {
    loads++;
    if (failLoad) throw StateError('조회 실패');
    return week;
  }

  @override
  Future<void> saveWeek(List<WorkingHours?> value) async {
    saves++;
    if (failSave) throw StateError('저장 실패');
    await delaySave?.future;
    week = value;
  }
}

Future<void> _tap(WidgetTester tester, Finder target) async {
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  await tester.tap(target);
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadReviewFonts);

  testWidgets('미등록 트레이너는 저장 성공 후에만 홈으로 이동하고 재접속하면 바로 홈을 연다', (tester) async {
    final hours = _Hours()..failSave = true;
    await openReviewApp(tester, UserRole.trainer, hours: hours, isAdmin: true);
    expect(find.text('근무 시간 설정'), findsOneWidget);
    expect(find.byType(AppShellScaffold), findsNothing);
    expect(find.text('휴무'), findsNWidgets(7));
    expect(hours.saves, 0);
    await captureReview(tester, 'hours_first');
    await _tap(tester, find.text('월요일'));
    await _tap(tester, find.text('09:00'));
    await _tap(tester, find.text('09:10').last);
    await _tap(tester, find.text('저장하고 시작하기'));
    expect(find.textContaining('저장하지 못했습니다'), findsOneWidget);
    expect(find.text('09:10 – 18:00'), findsOneWidget);
    expect(find.byType(AppShellScaffold), findsNothing);

    hours.failSave = false;
    await _tap(tester, find.text('저장하고 시작하기'));
    expect(hours.week, hasLength(7));
    expect(hours.week!.first!.start, 550);
    expect(hours.week!.skip(1).every((h) => h == null), isTrue);
    expect(find.text('근무 시간 설정'), findsNothing);
    expect(find.text('이서윤님 수업 기록'), findsOneWidget);
    expect(
      Navigator.canPop(tester.element(find.byType(AppShellScaffold))),
      isFalse,
    );

    // 새 앱 인스턴스에 같은 계정의 서버 데이터만 주입해 기기 로컬 플래그 의존을 막는다.
    await tester.pumpWidget(const SizedBox.shrink());
    await openReviewApp(tester, UserRole.trainer, hours: hours);
    expect(find.byType(AppShellScaffold), findsOneWidget);
    expect(hours.loads, 2);
  });

  testWidgets('전 요일 휴무는 확인 후 저장하고 설정에서 다시 근무를 열 수 있다', (tester) async {
    final hours = _Hours();
    await openReviewApp(tester, UserRole.trainer, hours: hours);
    await _tap(tester, find.text('저장하고 시작하기'));
    await _tap(tester, find.text('요일 선택하기'));
    expect(hours.saves, 0);
    await _tap(tester, find.text('저장하고 시작하기'));
    await _tap(tester, find.text('휴무로 저장'));
    expect(hours.week!.every((day) => day == null), isTrue);

    await tester.pumpWidget(const SizedBox.shrink());
    await openReviewApp(tester, UserRole.trainer, hours: hours);
    await _tap(tester, find.byTooltip('설정'));
    await _tap(tester, find.text('근무 시간'));
    expect(find.text('휴무'), findsNWidgets(7));
    await _tap(tester, find.text('금요일'));
    await _tap(tester, find.text('근무 시간 저장'));
    expect(find.text('설정'), findsOneWidget);
    expect(hours.week![4]!.start, 540);
    // 다른 기기에서 수정한 내용도 설정을 다시 열 때 반영한다.
    hours.week![4] = WorkingHours(720, 1080);
    await _tap(tester, find.text('근무 시간'));
    expect(find.text('12:00 – 18:00'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(hours.saves, 2);
  });

  testWidgets('설정에서 저장한 직후 뒤로 가도 늦은 응답이 설정까지 닫지 않는다', (tester) async {
    final hours = _Hours()
      ..week = List.filled(7, null)
      ..delaySave = Completer<void>();
    await openReviewApp(tester, UserRole.trainer, hours: hours);
    await _tap(tester, find.byTooltip('설정'));
    await _tap(tester, find.text('근무 시간'));
    await _tap(tester, find.text('금요일'));
    await _tap(tester, find.text('근무 시간 저장'));
    expect(find.text('저장 중'), findsOneWidget);
    // 화면 전환 효과가 끝나기 전에 응답이 오면 편집 화면의 context가 아직 살아 있다.
    await tester.pageBack();
    hours.delaySave!.complete();
    await tester.pumpAndSettle();
    expect(find.text('설정'), findsOneWidget);
    expect(hours.saves, 1);
    expect(hours.week![4], isNotNull);
  });

  test('휴게 시간은 10분 단위이고 앞뒤로 수업 한 회가 가능해야 한다', () {
    expect(() => WorkBreak(705, 780), throwsArgumentError);
    expect(() => WorkBreak(720, 720), throwsArgumentError);
    expect(
      () => WorkingHours(540, 720, rest: WorkBreak(720, 780)),
      throwsArgumentError,
    );
    expect(WorkingHours(540, 590).suggestedBreak, isNull);
    expect(WorkingHours(540, 640, rest: WorkBreak(580, 600)).canBook, isFalse);
    expect(WorkingHours(540, 600).suggestedBreak!.start, 590);
    expect(
      koreaBookingDate(DateTime.utc(2026, 12, 31, 15)),
      DateTime(2027, 1, 1),
    );
  });

  testWidgets('점심시간을 복사하고 특정 요일에서만 해제할 수 있다', (tester) async {
    final hours = _Hours();
    await openReviewApp(tester, UserRole.trainer, hours: hours);
    await _tap(tester, find.text('월요일'));
    await _tap(tester, find.text('휴게 시간'));
    expect(find.text('휴게 12:00 – 13:00'), findsOneWidget);
    await _tap(tester, find.text('13:00'));
    await _tap(tester, find.text('13:10').last);
    await _tap(tester, find.text('다른 요일에 복사'));
    expect(find.textContaining('휴게 시간 12:00'), findsOneWidget);
    await _tap(tester, find.text('화요일').last);
    await _tap(tester, find.text('복사'));
    expect(find.text('휴게 12:00 – 13:10'), findsNWidgets(2));
    await _tap(tester, find.text('월요일'));
    await _tap(tester, find.text('휴게 시간'));
    await _tap(tester, find.text('저장하고 시작하기'));
    expect(hours.week!.first!.rest, isNull);
    expect(hours.week![1]!.rest!.end, 790);
  });

  testWidgets('날짜 휴무 추가와 해제를 확인하고 실패 시 기존 목록을 유지한다', (tester) async {
    final hours = _Hours()..week = List.filled(7, null);
    await openReviewApp(tester, UserRole.trainer, hours: hours);
    await _tap(tester, find.byTooltip('설정'));
    await _tap(tester, find.text('날짜별 휴무'));
    await _tap(tester, find.text('휴무일 추가'));
    final target = DateUtils.addDaysToDate(koreaBookingDate(DateTime.now()), 1);
    Navigator.of(tester.element(find.byType(DatePickerDialog))).pop(target);
    await tester.pumpAndSettle();
    expect(hours.closedDates, [target]);
    await _tap(tester, find.text('휴무 해제'));
    await _tap(tester, find.text('취소'));
    expect(hours.closedDates, [target]);
    hours.failSave = true;
    await _tap(tester, find.text('휴무 해제'));
    await _tap(tester, find.text('해제'));
    expect(find.textContaining('변경하지 못했습니다'), findsOneWidget);
    expect(hours.closedDates, [target]);
    hours.failSave = false;
    await _tap(tester, find.text('휴무 해제'));
    await _tap(tester, find.text('해제'));
    expect(hours.closedDates, isEmpty);
    expect(hours.saves, 0);
  });

  testWidgets('조회 실패는 새 계정으로 간주하지 않고 재시도와 로그아웃을 제공한다', (tester) async {
    final hours = _Hours()..failLoad = true;
    await openReviewApp(tester, UserRole.trainer, hours: hours);
    expect(find.text('근무 시간을 불러오지 못했습니다.'), findsOneWidget);
    expect(find.byTooltip('로그아웃'), findsOneWidget);
    expect(find.byType(Switch), findsNothing);
    hours
      ..failLoad = false
      ..week = List.filled(7, null);
    await _tap(tester, find.text('다시 시도'));
    expect(find.byType(AppShellScaffold), findsOneWidget);
    expect(hours.saves, 0);
  });

  testWidgets('회원은 트레이너 근무표를 조회하지 않고 설정에 수정 메뉴도 없다', (tester) async {
    final hours = _Hours();
    await openReviewApp(tester, UserRole.member, hours: hours);
    await _tap(tester, find.byTooltip('설정'));
    expect(find.text('근무 시간'), findsNothing);
    expect(find.text('날짜별 휴무'), findsNothing);
    expect(find.text('문의하기'), findsOneWidget);
    expect(hours.loads, 0);
  });

  testWidgets('작은 화면에 큰 글자를 쓰더라도 첫 등록과 전 요일 휴무 확인이 가능하다', (tester) async {
    final hours = _Hours();
    await openReviewApp(
      tester,
      UserRole.trainer,
      hours: hours,
      width: 320,
      scale: 1.4,
      dark: true,
    );
    await _tap(tester, find.text('저장하고 시작하기'));
    await _tap(tester, find.text('요일 선택하기'));
    await _tap(tester, find.text('일요일'));
    await _tap(tester, find.text('저장하고 시작하기'));
    expect(hours.week!.last, isNotNull);
    expect(tester.takeException(), isNull);
  });

  test('저장 도중 계정이 바뀌어도 다음 트레이너의 근무표 등록으로 처리하지 않는다', () async {
    final userId = StateProvider<String>((_) => 'first');
    final hours = _Hours()..delaySave = Completer<void>();
    final container = ProviderContainer(
      overrides: [
        authStateProvider.overrideWith(
          (ref) => Stream.value(
            User(
              id: ref.watch(userId),
              appMetadata: const {},
              userMetadata: const {},
              aud: 'test',
              createdAt: '',
            ),
          ),
        ),
        currentRoleInfoProvider.overrideWith(
          (ref) async => UserRoleInfo(
            role: UserRole.trainer,
            isAdmin: false,
            resolvedForUserId: ref.watch(userId),
          ),
        ),
        workingHoursRepositoryProvider.overrideWithValue(hours),
      ],
    );
    addTearDown(container.dispose);
    Future<void> resolveAccount() async {
      await container.read(authStateProvider.future);
      await container.read(currentRoleInfoProvider.future);
      await container.pump();
      expect(await container.read(trainerHoursSetupProvider.future), isFalse);
    }

    await resolveAccount();
    // 같은 사용자의 토큰 갱신으로 역할을 다시 확인할 때는 근무표를 다시 읽지 않는다.
    container.invalidate(currentRoleInfoProvider);
    await resolveAccount();
    expect(hours.loads, 1);
    final saving = container
        .read(trainerHoursSetupProvider.notifier)
        .save('first', List<WorkingHours?>.filled(7, null));
    container.read(userId.notifier).state = 'second';
    await resolveAccount();
    hours.delaySave!.complete();
    await saving;
    expect(container.read(activeTrainerIdProvider), 'second');
    expect(await container.read(trainerHoursSetupProvider.future), isFalse);
    expect(hours.loads, 2);
  });
}
