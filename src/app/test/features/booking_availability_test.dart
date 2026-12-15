import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gyman/domain/booking_hours.dart';
import 'package:gyman/domain/models/enums.dart';
import 'package:gyman/domain/models/session.dart';
import 'package:gyman/features/member/booking/member_booking_providers.dart';
import 'package:gyman/features/member/booking/member_booking_repository.dart';
import 'package:gyman/features/member/booking/request_booking_dialog.dart';
import 'package:gyman/features/trainer/booking/working_hours_repository.dart';
import 'package:gyman/features/trainer/booking/working_hours_screen.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

class _Week extends Fake implements WorkingHoursRepository {
  List<WorkingHours?>? week;
  bool fail = false;

  @override
  Future<List<WorkingHours?>?> loadWeek() async => week;

  @override
  Future<void> saveWeek(List<WorkingHours?> values) async {
    if (fail) throw StateError('저장 실패');
    week = values;
  }
}

class _Member extends Fake implements MemberBookingRepository {
  bool fail = false;
  bool changed = false;
  DateTime? requested;
  final queries = <BookingDay>[];
  BookingAvailability result = const BookingAvailability(
    configured: true,
    minutes: [950, 960, 970],
  );

  @override
  Future<BookingAvailability> availability({
    required String contractId,
    required DateTime day,
  }) async {
    queries.add((contractId: contractId, day: day));
    if (fail) throw StateError('내부 정보');
    return result;
  }

  @override
  Future<Session> requestBooking({
    required String contractId,
    required DateTime scheduledAt,
    String? memo,
  }) async {
    if (changed) {
      result = const BookingAvailability(configured: true, minutes: []);
      throw const PostgrestException(message: '내부 정보', code: 'PT422');
    }
    requested = scheduledAt;
    return Session(
      id: '신청',
      contractId: contractId,
      scheduledAt: scheduledAt,
      status: SessionStatus.requested,
      createdAt: DateTime.now(),
    );
  }
}

Future<void> _tap(WidgetTester tester, String text) async {
  final item = find.text(text).last;
  await tester.ensureVisible(item);
  await tester.pumpAndSettle();
  await tester.tap(item);
  await tester.pumpAndSettle();
}

Future<void> _open(
  WidgetTester tester, {
  _Member? member,
  _Week? trainer,
  int count = 1,
}) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        if (trainer != null)
          workingHoursRepositoryProvider.overrideWithValue(trainer),
        if (member != null)
          memberBookingRepositoryProvider.overrideWithValue(member),
        memberBookableContractsProvider.overrideWith(
          (ref) async => [
            for (var i = 1; i <= count; i++)
              BookableContract(
                contractId: '$i',
                totalSessions: i,
                remainingSessions: i,
                startDate: DateTime(2026),
              ),
          ],
        ),
      ],
      child: MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () {
                if (trainer != null) {
                  showWorkingHours(context);
                } else {
                  showRequestBookingDialog(context);
                }
              },
              child: const Text('열기'),
            ),
          ),
        ),
      ),
    ),
  );
  await _tap(tester, '열기');
}

void main() {
  testWidgets('휴대폰에서 날짜를 바꾸면 메모는 유지하고 새로 선택해야 신청할 수 있다', (tester) async {
    await tester.binding.setSurfaceSize(const Size(360, 640));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final member = _Member();
    await _open(tester, member: member);
    await _tap(tester, '15:50');
    await tester.enterText(find.byType(TextField), '날짜 변경');
    final calendar = find.byIcon(Icons.calendar_today_outlined);
    await tester.ensureVisible(calendar);
    await tester.tap(calendar);
    await tester.pumpAndSettle();
    final nextDay = DateUtils.addDaysToDate(member.queries.single.day, 1);
    Navigator.of(tester.element(find.byType(DatePickerDialog))).pop(nextDay);
    await tester.pumpAndSettle();
    expect(member.queries.last.day, nextDay);
    expect(find.text('날짜 변경'), findsOneWidget);
    expect(
      tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
      isNull,
    );
  });

  test('하루 마지막 시작은 23시 10분이며 50분 미만이나 10분 단위 밖의 입력은 거부한다', () {
    final late = WorkingHours(540, 1080).withStart(1390);
    expect(minuteLabel(late.end), '24:00');
    expect(() => WorkingHours(540, 580), throwsArgumentError);
    expect(() => WorkingHours(545, 650), throwsArgumentError);
    expect(() => WorkingHours(1400, 1450), throwsArgumentError);
    expect(
      () => BookingAvailability.fromJson({
        'configured': false,
        'minutes': [900],
      }),
      throwsFormatException,
    );
  });

  test('신청 화면을 열어 둔 동안 이미 지난 시작 시각을 제외한다', () {
    final times = BookingAvailability.fromJson({
      'configured': true,
      'minutes': [900, 910, 920],
    });
    expect(
      times.upcoming(DateTime(2026, 12, 15), DateTime(2026, 12, 15, 15, 10)),
      [920],
    );
    expect(
      times.upcoming(DateTime(2026, 12, 16), DateTime(2026, 12, 15, 15, 10)),
      [900, 910, 920],
    );
  });

  testWidgets('트레이너는 미등록에서 요일을 켜고 저장 실패 후 입력을 유지한다', (tester) async {
    await tester.binding.setSurfaceSize(const Size(360, 640));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final coach = _Week()..fail = true;
    await _open(tester, trainer: coach);
    expect(find.textContaining('회원 신청이 중지'), findsOneWidget);
    await _tap(tester, '월요일');
    await _tap(tester, '09:00');
    await _tap(tester, '09:10');
    await _tap(tester, '근무 시간 저장');
    expect(find.textContaining('저장하지 못했습니다'), findsOneWidget);
    coach.fail = false;
    await _tap(tester, '근무 시간 저장');
    expect(coach.week, hasLength(7));
    expect(coach.week!.first!.start, 550);
    expect(coach.week!.first!.end, 1080);
    expect(coach.week!.skip(1).every((day) => day == null), isTrue);
    await _tap(tester, '열기');
    expect(find.text('09:10'), findsOneWidget);
    await _tap(tester, '월요일');
    await _tap(tester, '모든 요일 휴무로 저장');
    expect(coach.week!.every((day) => day == null), isTrue);
  });

  testWidgets('근무 시간 미등록과 휴무를 구분하고 신청을 막는다', (tester) async {
    final member = _Member()
      ..result = const BookingAvailability(configured: false, minutes: []);
    await _open(tester, member: member);
    expect(find.textContaining('근무 시간을 등록하지'), findsOneWidget);
    expect(
      tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
      isNull,
    );
    member.result = const BookingAvailability(configured: true, minutes: []);
    await tester.tap(find.byTooltip('가능한 시간 새로고침'));
    await tester.pumpAndSettle();
    expect(find.textContaining('다른 날짜를 선택'), findsOneWidget);
    expect(find.byType(ChoiceChip), findsNothing);
    expect(
      tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
      isNull,
    );
  });

  testWidgets('조회 실패 후 재시도하고 선택한 16시 10분 그대로 신청한다', (tester) async {
    final member = _Member()..fail = true;
    await _open(tester, member: member);
    expect(find.textContaining('내부 정보'), findsNothing);
    member.fail = false;
    await _tap(tester, '다시 시도');
    expect(find.text('15:00'), findsNothing);
    await _tap(tester, '15:50');
    expect(find.textContaining('15:50~16:40'), findsOneWidget);
    await _tap(tester, '15시');
    await _tap(tester, '16시');
    expect(
      tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
      isNull,
    );
    await _tap(tester, '16:10');
    await _tap(tester, '신청');
    expect(member.requested, bookingStart(member.queries.last.day, 970));
    expect(find.text('예약 신청'), findsNothing);
  });

  testWidgets('계약을 선택하기 전에는 조회하지 않고 계약 변경 시 시간을 초기화한다', (tester) async {
    final member = _Member();
    await _open(tester, member: member, count: 2);
    expect(member.queries, isEmpty);
    await tester.tap(find.byType(DropdownButtonFormField<String>));
    await tester.pumpAndSettle();
    await _tap(tester, '1회 PT · 잔여 1');
    await _tap(tester, '15:50');
    await _tap(tester, '1회 PT · 잔여 1');
    await _tap(tester, '2회 PT · 잔여 2');
    expect(member.queries.map((q) => q.contractId), ['1', '2']);
    expect(
      tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
      isNull,
    );
  });

  testWidgets('조회 후 휴무로 바뀐 경우 메모를 남기고 시간을 다시 받는다', (tester) async {
    final member = _Member()..changed = true;
    await _open(tester, member: member);
    await _tap(tester, '15:50');
    await tester.enterText(find.byType(TextField), '메모 유지');
    await _tap(tester, '신청');
    expect(member.queries, hasLength(2));
    expect(find.text('메모 유지'), findsOneWidget);
    expect(find.textContaining('다른 날짜를 선택'), findsOneWidget);
    expect(find.textContaining('지금은 신청할 수 없는 시간'), findsOneWidget);
    expect(find.textContaining('내부 정보'), findsNothing);
  });
}
