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

// 기기의 시간대가 달라도 서버의 휴무 등록 가능 기간과 같은 달력 날짜를 사용한다.
DateTime koreaBookingDate(DateTime now) {
  final korea = now.toUtc().add(const Duration(hours: 9));
  return DateTime(korea.year, korea.month, korea.day);
}

/// 휴게 시간은 수업보다 짧아도 된다. 근무 시간과 분리해 10분 단위만 검사한다.
class WorkBreak {
  final int start;
  final int end;

  WorkBreak(this.start, this.end) {
    if (start < 0 ||
        end > endOfDay ||
        start >= end ||
        start % bookingStep != 0 ||
        end % bookingStep != 0) {
      throw ArgumentError('휴게 시간은 10분 단위로 설정해 주세요.');
    }
  }

  String get label => '${minuteLabel(start)} – ${minuteLabel(end)}';
}

/// 한 요일의 근무 구간. 휴무는 구간 없이 저장한다.
class WorkingHours {
  final int start;
  final int end;

  final WorkBreak? rest;

  WorkingHours(this.start, this.end, {this.rest}) {
    if (start < 0 ||
        end > endOfDay ||
        start % bookingStep != 0 ||
        end % bookingStep != 0 ||
        end - start < kDefaultSessionDuration.inMinutes) {
      throw ArgumentError('근무 시간은 10분 단위로 최소 50분이어야 합니다.');
    }
    if (rest != null && (rest!.start < start || rest!.end > end)) {
      throw ArgumentError('휴게 시간은 근무 시간 안에 있어야 합니다.');
    }
  }

  // 두 시각을 차례로 편집하는 동안은 임시로 비어 있는 근무표도 보여 주고 저장만 막는다.
  bool get canBook {
    final pause = rest;
    final duration = kDefaultSessionDuration.inMinutes;
    return pause == null ||
        pause.start - start >= duration ||
        end - pause.end >= duration;
  }

  WorkingHours withBreak(WorkBreak? value) =>
      WorkingHours(start, end, rest: value);

  /// 일반 근무에는 점심 한 시간을 제안하고, 짧은 근무에는 수업 한 회를 남긴다.
  WorkBreak? get suggestedBreak {
    final duration = kDefaultSessionDuration.inMinutes;
    if (end - start < duration + bookingStep) return null;
    const noon = 12 * 60;
    if (start <= noon &&
        end >= noon + 60 &&
        (noon - start >= duration || end - noon - 60 >= duration)) {
      return WorkBreak(noon, noon + 60);
    }
    final length = (end - start - duration).clamp(bookingStep, 60);
    final middle =
        start + ((end - start - length) ~/ (2 * bookingStep)) * bookingStep;
    final first = middle - start >= duration ? middle : start + duration;
    return WorkBreak(first, first + length);
  }

  // 늦은 시작으로 옮길 때만 종료를 밀어 이전에 설정한 퇴근 시각을 최대한 유지한다.
  WorkingHours withStart(int minute) {
    final earliestEnd = minute + kDefaultSessionDuration.inMinutes;
    return WorkingHours(
      minute,
      end < earliestEnd ? earliestEnd : end,
      rest: rest,
    );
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
      rest: row['break_start'] == null ? null : WorkBreak(row['break_start'] as int, row['break_end'] as int),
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
