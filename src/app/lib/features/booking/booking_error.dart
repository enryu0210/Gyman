import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// 다른 회원의 일정과 DB 내부 정보가 노출되지 않도록 예약 화면은 오류 코드만 해석한다.
String bookingErrorMessage(Object? error) {
  if (error is PostgrestException) {
    // 0043의 선점 실패만 해당한다. 다른 고유 키 오류까지 시간 충돌로 안내하면 안 된다.
    if (error.code == 'PT409') {
      return '이미 신청 또는 예약된 시간입니다. 다른 시간을 선택해 주세요.';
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
