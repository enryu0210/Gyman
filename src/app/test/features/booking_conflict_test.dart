import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gyman/domain/booking_hours.dart';
import 'package:gyman/domain/models/enums.dart';
import 'package:gyman/domain/models/pt_contract.dart';
import 'package:gyman/domain/models/session.dart';
import 'package:gyman/features/auth/auth_providers.dart';
import 'package:gyman/features/booking/booking_error.dart';
import 'package:gyman/features/booking/booking_time.dart';
import 'package:gyman/features/member/booking/member_booking_providers.dart';
import 'package:gyman/features/member/booking/member_booking_repository.dart';
import 'package:gyman/features/member/booking/request_booking_dialog.dart';
import 'package:gyman/features/trainer/booking/request_action_sheet.dart';
import 'package:gyman/features/trainer/contract/contract_providers.dart';
import 'package:gyman/features/trainer/contract/contract_repository.dart';
import 'package:gyman/features/trainer/session_log/add_booking_dialog.dart';
import 'package:gyman/features/trainer/session_log/booking_status_sheet.dart';
import 'package:gyman/features/trainer/session_log/session_providers.dart';
import 'package:gyman/features/trainer/session_log/session_repository.dart';
import 'package:supabase_flutter/supabase_flutter.dart'
    show PostgrestException, User;

const _conflict = PostgrestException(message: '내부 정보', code: 'PT409');
const _notice = '다른 신청이나 예약과 시간이 겹칩니다. 다른 시간을 선택해 주세요.';

// 두 역할 모두 실제 컨트롤러를 거치되 다른 기기에서 먼저 신청한 상황을 재현한다.
class _MemberBookings extends Fake implements MemberBookingRepository {
  bool _taken = false;

  @override
  Future<BookingAvailability> availability({
    required String contractId,
    required DateTime day,
  }) async => BookingAvailability(
    configured: true,
    minutes: _taken ? [950] : [900, 950],
  );

  @override
  Future<Session> requestBooking({
    required String contractId,
    required DateTime scheduledAt,
    String? memo,
  }) async {
    _taken = true;
    throw _conflict;
  }
}

class _TrainerBookings extends Fake implements SessionRepository {
  @override
  Future<Session> createScheduledSession({
    required NewBookingInput input,
    required String trainerId,
  }) async => throw _conflict;

  @override
  Future<Session> approveRequest({
    required String sessionId,
    DateTime? newScheduledAt,
  }) async => throw _conflict;

  @override
  Future<Session> markStatus({
    required String sessionId,
    required SessionStatus status,
    String? memo,
  }) async => throw _conflict;
}

class _Trainer extends Fake implements User {
  @override
  String get id => 'trainer';
}

final _date = DateTime(2035, 11, 9, 15);
final _session = Session(
  id: 'session',
  contractId: 'contract',
  scheduledAt: _date,
  status: SessionStatus.requested,
  createdAt: _date,
);

Future<void> _open(
  WidgetTester tester,
  void Function(BuildContext) open,
) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        authStateProvider.overrideWith((ref) => Stream.value(_Trainer())),
        memberBookingRepositoryProvider.overrideWithValue(_MemberBookings()),
        sessionRepositoryProvider.overrideWithValue(_TrainerBookings()),
        memberBookableContractsProvider.overrideWith(
          (ref) async => [
            BookableContract(
              contractId: 'contract',
              totalSessions: 5,
              remainingSessions: 5,
              startDate: _date,
            ),
          ],
        ),
        contractsForMemberProvider('member').overrideWith(
          (ref) async => [
            PtContract(
              id: 'contract',
              memberId: 'member',
              trainerId: 'trainer',
              totalSessions: 5,
              startDate: _date,
              createdAt: _date,
            ),
          ],
        ),
        contractStatusForMemberProvider('member').overrideWith(
          (ref) async => [
            ContractStatusRow(
              contractId: 'contract',
              memberId: 'member',
              trainerId: 'trainer',
              totalSessions: 5,
              usedSessions: 0,
              remainingSessions: 5,
              startDate: _date,
            ),
          ],
        ),
      ],
      child: MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => open(context),
              child: const Text('열기'),
            ),
          ),
        ),
      ),
    ),
  );
  // 실제 앱에서는 로그인 후에 예약 창을 열므로 스트림의 첫 사용자를 먼저 받는다.
  ProviderScope.containerOf(
    tester.element(find.text('열기')),
    listen: false,
  ).read(authStateProvider);
  await tester.pump();
  await tester.tap(find.text('열기'));
  await tester.pumpAndSettle();
}

Future<void> _checkConflict(WidgetTester tester, String action) async {
  await tester.ensureVisible(find.text(action));
  await tester.tap(find.text(action));
  await tester.pumpAndSettle();
  expect(find.text(_notice), findsOneWidget);
  expect(find.textContaining('내부 정보'), findsNothing);
  expect(find.text(action), findsOneWidget);
}

void main() {
  test('예약 구간은 DB와 같은 분 단위로 표시하고 다음 날 종료를 구분한다', () {
    expect(formatBookingTime(_date), '15:00~15:50');
    expect(
      formatBookingTime(DateTime.utc(2035, 11, 9, 15, 0, 59)),
      '15:00~15:50',
    );
    expect(
      formatBookingTime(DateTime(2035, 12, 31, 23, 40)),
      '23:40~다음 날 00:30',
    );
  });

  test('다른 DB 오류를 시간 충돌로 오인하거나 원문을 노출하지 않는다', () {
    const other = PostgrestException(message: '내부 정보', code: '23505');
    expect(bookingErrorMessage(other), isNot(_notice));
    expect(bookingErrorMessage(other), isNot(contains('내부 정보')));
    const stale = PostgrestException(message: '처리됨', code: 'PGRST116');
    expect(bookingErrorMessage(stale), contains('새로고침'));
  });

  testWidgets('회원 신청이 거절돼도 입력한 메모를 유지한다', (tester) async {
    await _open(tester, showRequestBookingDialog);
    expect(
      tester
          .widget<FilledButton>(find.widgetWithText(FilledButton, '신청'))
          .onPressed,
      isNull,
    );
    await tester.ensureVisible(find.text('15:00'));
    await tester.tap(find.text('15:00'));
    await tester.pumpAndSettle();
    expect(find.textContaining('15:00~15:50'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '오전도 가능합니다');
    await _checkConflict(tester, '신청');
    expect(find.text('오전도 가능합니다'), findsOneWidget);
    expect(find.text('15:00'), findsNothing);
    expect(find.text('15:50'), findsOneWidget);
  });

  testWidgets('트레이너 직접 예약 충돌을 등록 창에 표시한다', (tester) async {
    await _open(tester, (ctx) => showAddBookingDialog(ctx, memberId: 'member'));
    expect(find.textContaining(RegExp(r'\d\d:00~\d\d:50')), findsOneWidget);
    await _checkConflict(tester, '등록');
  });

  testWidgets('승인 실패 후에도 시트에서 일정을 변경할 수 있다', (tester) async {
    await _open(
      tester,
      (ctx) => showRequestActionSheet(
        ctx,
        session: _session,
        memberId: 'member',
        memberName: '회원',
      ),
    );
    await _checkConflict(tester, '승인');
    expect(find.textContaining('15:00~15:50'), findsOneWidget);
    expect(find.text('일정 변경'), findsOneWidget);
  });

  testWidgets('이미 다른 신청이 들어온 시간으로 복원하면 충돌을 표시한다', (tester) async {
    await _open(
      tester,
      (ctx) => showBookingStatusSheet(
        ctx,
        session: _session.copyWith(status: SessionStatus.canceled),
        memberId: 'member',
        memberName: '회원',
      ),
    );
    expect(find.textContaining('15:00~15:50'), findsOneWidget);
    await tester.tap(find.text('예정 (변경 없음)'));
    await tester.pumpAndSettle();
    await _checkConflict(tester, '저장');
  });
}
