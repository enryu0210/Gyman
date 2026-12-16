/// 서버는 수업 시각을 오프셋 없이 받아 UTC 열에 같은 숫자로 저장한다.
/// 실제 순간을 변환하면 한국에서 9시간이 더해져 홈과 일정의 상태가 늦게 바뀐다.
/// 알림 발송이나 생성 시각이 아닌 수업 시각 비교에만 쓴다.
DateTime sessionTime(DateTime value) => value.isUtc
    ? DateTime(
        value.year,
        value.month,
        value.day,
        value.hour,
        value.minute,
        value.second,
        value.millisecond,
        value.microsecond,
      )
    : value;
