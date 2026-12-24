import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gyman/core/util/clock_providers.dart';
import 'package:gyman/domain/booking_hours.dart';
import 'package:gyman/domain/models/body_measurement.dart';
import 'package:gyman/domain/models/enums.dart';
import 'package:gyman/domain/models/session.dart';
import 'package:gyman/domain/models/session_record.dart';
import 'package:gyman/domain/pt_reminder.dart';
import 'package:gyman/domain/weight_trend.dart';
import 'package:gyman/features/auth/auth_providers.dart';
import 'security_samples.dart';
import 'package:gyman/features/auth/role_repository.dart';
import 'package:gyman/features/member/records/member_records_providers.dart';
import 'package:gyman/features/member/records/member_records_repository.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show User;
import 'package:flutter_test/flutter_test.dart';
import 'package:gyman/features/member/attendance/member_attendance_providers.dart';
import 'package:gyman/features/member/attendance/member_attendance_repository.dart';
import 'package:gyman/features/member/booking/member_booking_providers.dart';
import 'package:gyman/features/member/booking/member_booking_repository.dart';
import 'package:gyman/features/member/chat/member_chat_providers.dart';
import 'package:gyman/features/member/home/member_home_providers.dart';
import 'package:gyman/features/member/home/member_home_repository.dart';
import 'package:gyman/features/member/notices/member_notices_providers.dart';
import 'package:gyman/features/member/notices/member_notices_repository.dart';
import 'package:gyman/features/member/notifications/pt_reminder_providers.dart';
import 'package:gyman/features/member/progress/member_progress_providers.dart';
import 'package:gyman/features/member/progress/member_progress_repository.dart';
import 'package:gyman/features/trainer/booking/working_hours_repository.dart';
import 'package:gyman/features/trainer/ai_review/ai_review_providers.dart';
import 'package:gyman/features/trainer/chat/trainer_chat_providers.dart';
import 'package:gyman/features/trainer/session_log/session_providers.dart';
import 'package:gyman/features/trainer/session_log/session_repository.dart';

// 실제 회원 정보와 알림 서비스를 사용하지 않고 모든 화면에 같은 기준 시각을 적용한다.
final sampleNow = DateTime(2026, 12, 16, 15, 30);

class _SilentReminder extends PtReminderLeadController {
  @override
  Future<PtReminderLead> build() async => PtReminderLead.off;
  @override
  Future<void> resync() async {}
}

TrainerBookingRow sampleBooking(
  String name,
  int hour,
  SessionStatus status, {
  int day = 16,
}) => TrainerBookingRow(
  memberId: name,
  memberName: name,
  session: Session(
    id: '$name-$day-$hour',
    contractId: 'contract',
    scheduledAt: DateTime.utc(2026, 12, day, hour),
    status: status,
    createdAt: sampleNow,
  ),
);

// 기존 회귀 검사의 기준일을 유지하면서 갤러리에서는 촬영 주간을 선택한다.
List<TrainerBookingRow> _sampleWeek(int day) => [
  sampleBooking('서지호', 10, SessionStatus.done, day: day),
  sampleBooking('정유진', 14, SessionStatus.scheduled, day: day),
  sampleBooking('이서윤', 16, SessionStatus.scheduled, day: day),
  sampleBooking('윤도현', 17, SessionStatus.scheduled, day: day),
  sampleBooking('김다은', 18, SessionStatus.requested, day: day),
  sampleBooking('박민우', 20, SessionStatus.requested, day: day + 1),
];

SessionWithRecord sampleRecord(int day, int reps) {
  final session = sampleBooking(
    '이서윤',
    14,
    SessionStatus.done,
    day: day,
  ).session;
  return SessionWithRecord(
    session: session,
    record: SessionRecord(
      sessionId: session.id,
      createdAt: sampleNow,
      updatedAt: sampleNow,
      exercises: [
        Exercise(
          name: '백 스쿼트',
          sets: [
            const ExerciseSet(weight: 40, reps: 10),
            ExerciseSet(weight: 45, reps: reps),
          ],
        ),
      ],
    ),
  );
}

class _SampleUser extends Fake implements User {
  @override
  String get id => 'sample';
}

// 기존 화면 예시는 이미 근무표를 저장한 계정으로 연다. 첫 접속 검증만 빈 저장소를 주입한다.
class _SampleHours extends Fake implements WorkingHoursRepository {
  @override
  Future<List<WorkingHours?>?> loadWeek() async => [
    for (var i = 0; i < 7; i++)
      if (i < 5) WorkingHours(540, i == 4 ? 1020 : 1080) else null,
  ];
}

List<Override> samples({
  UserRole role = UserRole.member,
  bool isAdmin = false,
  bool serviceOperator = false,
  DateTime? clock,
  int pendingReviews = 0,
  WorkingHoursRepository? hours,
  List<MemberNotice> notices = const [],
  List<BodyMeasurement> measurements = const [],
}) {
  final today = clock ?? sampleNow;
  final day = today.day;
  final sampleWeek = _sampleWeek(day);
  final next = sampleWeek[2].session;
  return [
    nowProvider.overrideWithValue(today),
    ...sampleSecurity(),
    authStateProvider.overrideWith((ref) => Stream.value(_SampleUser())),
    currentRoleInfoProvider.overrideWith(
      (ref) async => UserRoleInfo(
        role: role,
        isAdmin: isAdmin || serviceOperator,
        isServiceOperator: serviceOperator,
        adminCenterId: isAdmin ? 'studio' : null,
        resolvedForUserId: 'sample',
      ),
    ),
    myRecordsProvider.overrideWith(
      (ref) async => [
        for (final row in [sampleRecord(day, 9), sampleRecord(day - 6, 8)])
          MemberSessionRecord(
            sessionId: row.session.id,
            scheduledAt: row.session.scheduledAt,
            record: row.record,
          ),
      ],
    ),
    myBookingsProvider.overrideWith((ref) async => [next]),
    isSupabaseReadyProvider.overrideWithValue(false),
    isAdminProvider.overrideWith((ref) async => isAdmin),
    pendingMessageReviewCountProvider.overrideWithValue(pendingReviews),
    trainerUnreadCountProvider.overrideWithValue(3),
    memberUnreadTotalProvider.overrideWith((ref) async => 2),
    myNoticesProvider.overrideWith((ref) async => notices),
    attendanceDataProvider.overrideWith(
      (ref) async => AttendanceData(
        ptByDay: {
          DateTime(2026, 12, day): [PtEntry(at: next.scheduledAt, done: false)],
        },
        selfDays: {DateTime(2026, 12, day - 2), DateTime(2026, 12, day - 1)},
      ),
    ),
    ptReminderLeadProvider.overrideWith(_SilentReminder.new),
    memberHomeSummaryProvider.overrideWith(
      (ref) async => MemberHomeSummary(
        memberName: '이서윤',
        recentMeasurements: measurements,
        nextSession: next,
        todaySessions: [next],
        contracts: [
          MemberContractStatus(
            contractId: 'contract',
            totalSessions: 10,
            usedSessions: 2,
            remainingSessions: 8,
            startDate: DateTime(2026, 12),
          ),
        ],
      ),
    ),
    memberBookableContractsProvider.overrideWith(
      (ref) async => [
        BookableContract(
          contractId: 'contract',
          totalSessions: 10,
          remainingSessions: 8,
          startDate: DateTime(2026, 12),
        ),
      ],
    ),
    bookingAvailabilityProvider.overrideWith(
      (ref, key) async => const BookingAvailability(
        configured: true,
        minutes: [
          570,
          580,
          590,
          600,
          900,
          910,
          920,
          930,
          940,
          950,
          960,
          970,
          1080,
          1090,
          1100,
          1110,
        ],
      ),
    ),
    workingHoursRepositoryProvider.overrideWithValue(hours ?? _SampleHours()),
    trainerBookingsProvider.overrideWith(
      (ref, monday) async => monday == bookingMonday(today) ? sampleWeek : [],
    ),
    trainerPendingRequestsProvider.overrideWith(
      (ref) async => sampleWeek
          .where((row) => row.session.status == SessionStatus.requested)
          .toList(),
    ),
    recentSessionsForMemberProvider('member').overrideWith(
      (ref) async => [sampleRecord(day, 9), sampleRecord(day - 6, 8)],
    ),
    sessionDetailProvider(
      '이서윤-$day-14',
    ).overrideWith((ref) async => sampleRecord(day, 9)),
    myProgressProvider.overrideWith(
      (ref) async => ProgressData(
        measurements: measurements,
        workouts: [
          for (final (index, weight) in [30, 35, 35, 40, 37, 42, 45].indexed)
            WorkoutEntry(
              date: DateTime(2026, 12, day - 14 + index * 2),
              exercises: [
                Exercise(
                  name: '백 스쿼트',
                  sets: [ExerciseSet(weight: weight, reps: 8)],
                ),
              ],
            ),
        ],
      ),
    ),
  ];
}
