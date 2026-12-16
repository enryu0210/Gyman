import '../../core/util/date_format_ko.dart';
import '../../domain/today_schedule.dart' show kDefaultSessionDuration;

/// 입력한 시각과 DB에서 읽은 시각을 같은 기준으로 보여 주기 위해
/// 시간대를 변환하지 않고 화면의 날짜와 분 단위로 계산한다.
String formatBookingTime(DateTime start) =>
    '${formatHm(start)}~${formatBookingEnd(start)}';

String formatBookingEnd(DateTime start) {
  final startMinute = DateTime.utc(
    start.year,
    start.month,
    start.day,
    start.hour,
    start.minute,
  );
  final end = startMinute.add(kDefaultSessionDuration);
  final nextDay = startMinute.day == end.day ? '' : '다음 날 ';
  return '$nextDay${formatHm(end)}';
}

/// 신청과 승인 화면에서 날짜를 바꿀 때도 끝나는 시각을 함께 확인할 수 있다.
String formatBookingDateTime(DateTime start) =>
    '${start.year}년 ${formatKoreanDateHeader(start)} ${formatBookingTime(start)}';
