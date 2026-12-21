import '../../../core/util/date_format_ko.dart';
import 'member_payment.dart';
import 'payment_contact.dart';

enum RecoveryFilter {
  all('전체'),
  action('연락 필요'),
  never('미연락'),
  missed('미응답'),
  broken('약속 경과'),
  soon('7일 내 예정'),
  week('연체 1~7일'),
  month('8~30일'),
  long('31일 이상');

  const RecoveryFilter(this.label);
  final String label;
}

// 날짜만 있는 값을 기기 시차나 일광 절약 시간에 따라 하루 덜 세지 않도록 한다.
int calendarDays(DateTime start, DateTime end) {
  DateTime key(DateTime d) => DateTime.utc(d.year, d.month, d.day);
  return key(end).difference(key(start)).inDays;
}

class RecoveryItem {
  RecoveryItem(this.member, this.contract);
  final MemberPayments member;
  final PaymentContract contract;
  PaymentContact? get last => contract.latestContact;
  DateTime get today => member.today;
  DateTime? get due => contract.due;
  int? get days => due == null ? null : calendarDays(due!, today);
  DateTime? get followUp => last?.followUp;
  DateTime? get promise => last?.promised;
  bool get broken => promise?.isBefore(today) ?? false;
  bool get contactedToday =>
      member.contracts.any((c) => c.latestContact?.date == today);

  // 여러 계약이 있어도 같은 회원에게 오늘 이미 연락했다면 자동 연락 대상에서는 뺀다.
  // 관리자가 직접 지정한 후속 연락 일정은 먼저 처리한다.
  bool get needsContact {
    if (followUp != null) return !followUp!.isAfter(today);
    if (contactedToday) return false;
    if (promise != null) return !promise!.isAfter(today);
    return (days ?? -1) >= 0;
  }

  String get dueLabel {
    final age = days;
    if (age == null) return '예정일 미정';
    if (age == 0) return '오늘 납부';
    return age > 0 ? '연체 $age일' : '납부 ${-age}일 전';
  }

  String? get promiseLabel {
    if (promise == null) return null;
    if (promise == today) return '오늘 납부 약속';
    return '${broken ? '약속 경과' : '납부 약속'}  ${formatKoreanDate(promise!)}';
  }

  String? get followUpLabel {
    if (followUp == null) return null;
    if (followUp == today) return '오늘 재연락';
    return '${followUp!.isBefore(today) ? '연락일 경과' : '다음 연락'}  ${formatKoreanDate(followUp!)}';
  }

  bool matches(RecoveryFilter filter) {
    final age = days ?? -9999;
    return switch (filter) {
      RecoveryFilter.all => true,
      RecoveryFilter.action => needsContact,
      RecoveryFilter.never => last == null,
      RecoveryFilter.missed => last?.result == ContactResult.missed,
      RecoveryFilter.broken => broken,
      RecoveryFilter.soon => age >= -7 && age <= 0,
      RecoveryFilter.week => age >= 1 && age <= 7,
      RecoveryFilter.month => age >= 8 && age <= 30,
      RecoveryFilter.long => age >= 31,
    };
  }
}

class RecoveryQueue {
  RecoveryQueue(PaymentBook book) {
    items =
        [
          for (final member in book.members)
            for (final c in member.contracts)
              if (c.outstanding > 0) RecoveryItem(member, c),
        ]..sort((a, b) {
          if (a.needsContact != b.needsContact) return a.needsContact ? -1 : 1;
          if (a.broken != b.broken) return a.broken ? -1 : 1;
          final byDays = (b.days ?? -9999999).compareTo(a.days ?? -9999999);
          if (byDays != 0) return byDays;
          return b.contract.outstanding.compareTo(a.contract.outstanding);
        });
  }
  late final List<RecoveryItem> items;
  int count(RecoveryFilter filter) => items
      .where((e) => e.matches(filter))
      .map((e) => e.member.id)
      .toSet()
      .length;

  // 먼저 계약에 조건을 적용한 뒤 회원별로 묶어 연체일과 금액이 다른 계약에서 섞이지 않게 한다.
  List<List<RecoveryItem>> groups(RecoveryFilter filter, String text) {
    final query = text.trim().toLowerCase();
    final result = <String, List<RecoveryItem>>{};
    for (final item in items) {
      if (item.matches(filter) &&
          item.member.name.toLowerCase().contains(query)) {
        (result[item.member.id] ??= []).add(item);
      }
    }
    return result.values.toList();
  }
}
