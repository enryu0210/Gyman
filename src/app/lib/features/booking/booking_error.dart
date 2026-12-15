import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// 다른 신청이 선점했거나 조회 이후 근무 시간이 바뀌었으면 선택지를 새로 받는다.
bool needsBookingRefresh(Object? error) =>
    error is PostgrestException &&
    (error.code == 'PT409' || error.code == 'PT422');

/// 다른 회원의 일정과 DB 내부 정보가 노출되지 않도록 예약 화면은 오류 코드만 해석한다.
String bookingErrorMessage(Object? error) {
  if (error is PostgrestException) {
    // 시작 시각이 달라도 수업 일부가 겹칠 수 있어 두 경우를 함께 안내한다.
    if (error.code == 'PT409') {
      return '다른 신청이나 예약과 시간이 겹칩니다. 다른 시간을 선택해 주세요.';
    }
    if (error.code == 'PT422') {
      return '지금은 신청할 수 없는 시간입니다. 가능한 시간을 다시 확인해 주세요.';
    }
    if (error.code == 'PGRST116') {
      return '이미 처리된 예약입니다. 목록을 새로고침해 주세요.';
    }
  }
  return '예약을 처리하지 못했습니다. 잠시 후 다시 시도해 주세요.';
}

/// 시트 뒤에 가려지는 알림 대신 입력한 내용과 오류를 함께 보여 준다.
class BookingError extends StatelessWidget {
  const BookingError(this.error, {super.key});

  final Object error;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      liveRegion: true,
      child: Padding(
        padding: const EdgeInsets.only(top: 8),
        child: Text(
          bookingErrorMessage(error),
          style: TextStyle(color: Theme.of(context).colorScheme.error),
        ),
      ),
    );
  }
}
