import 'today_schedule.dart' show kDefaultSessionDuration;

/// 근무표와 회원의 시작 시각은 DB의 0045와 같은 10분 단위를 사용한다.
const bookingStep = 10;
const endOfDay = 24 * 60;
final lastBookingStart = endOfDay - kDefaultSessionDuration.inMinutes;

/// 종료 시각 24시를 자정 0시로 바꾸지 않기 위해 분 단위를 유지한다.
String minuteLabel(int minute) {
  final hour = (minute ~/ 60).toString().padLeft(2, '0');
  final part = (minute % 60).toString().padLeft(2, '0');
  return '$hour:$part';
}

/// 한 요일의 근무 구간. 휴무는 구간 없이 저장한다.
class WorkingHours {
  final int start;
  final int end;

  WorkingHours(this.start, this.end) {
    if (start < 0 ||
        end > endOfDay ||
        start % bookingStep != 0 ||
        end % bookingStep != 0 ||
        end - start < kDefaultSessionDuration.inMinutes) {
      throw ArgumentError('근무 시간은 10분 단위로 최소 50분이어야 합니다.');
    }
  }

  // 늦은 시작으로 옮길 때만 종료를 밀어 이전에 설정한 퇴근 시각을 최대한 유지한다.
  WorkingHours withStart(int minute) {
    final earliestEnd = minute + kDefaultSessionDuration.inMinutes;
    return WorkingHours(minute, end < earliestEnd ? earliestEnd : end);
  }
}

/// 관리자 명단과 트레이너 설정에서 휴무와 미등록을 같은 기준으로 구분한다.
List<WorkingHours?>? parseWorkingWeek(List<Map<String, dynamic>> rows) {
  if (rows.isEmpty) return null;
  final week = List<WorkingHours?>.filled(7, null);
  for (final row in rows) {
    if (row['start_minute'] == null) continue;
    week[(row['weekday'] as int) - 1] = WorkingHours(
      row['start_minute'] as int,
      row['end_minute'] as int,
    );
  }
  return week;
}

/// 다른 회원의 정보는 받지 않는다. 미등록과 빈 시간이 없는 날만 구분한다.
class BookingAvailability {
  const BookingAvailability({required this.configured, required this.minutes});

  final bool configured;
  final List<int> minutes;

  factory BookingAvailability.fromJson(Map<String, dynamic> json) {
    final configured = json['configured'] as bool;
    final minutes = List<int>.from(json['minutes'] as List);
    if ((!configured && minutes.isNotEmpty) ||
        minutes.any(
          (m) => m < 0 || m > lastBookingStart || m % bookingStep != 0,
        )) {
      throw const FormatException('예약 가능한 시간을 확인할 수 없습니다.');
    }
    return BookingAvailability(configured: configured, minutes: minutes);
  }

  // 조회 창을 열어 둔 동안 지난 시각도 제거한다. 시간대 변환 없이 앱의 시계를 따른다.
  List<int> upcoming(DateTime day, DateTime now) => [
    for (final minute in minutes)
      if (bookingStart(day, minute).isAfter(now)) minute,
  ];
}

DateTime bookingStart(DateTime day, int minute) =>
    DateTime(day.year, day.month, day.day, minute ~/ 60, minute % 60);
