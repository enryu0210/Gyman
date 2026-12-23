import '../../../core/util/date_format_ko.dart';
import 'payment_contact.dart';

enum PayMethod {
  card('카드'),
  cash('현금'),
  transfer('계좌이체');

  const PayMethod(this.label);
  final String label;
}

enum PaymentFilter {
  all('전체'),
  overdue('연체'),
  today('오늘'),
  upcoming('예정'),
  open('미수'),
  unknown('미확인');

  const PaymentFilter(this.label);
  final String label;
}

enum PaymentAction { plan, pay, refund, full, voidEntry }

class PaymentChange {
  const PaymentChange(
    this.action, {
    this.amount,
    this.method,
    this.date,
    this.due,
    this.entryId,
  });
  final PaymentAction action;
  final int? amount;
  final PayMethod? method;
  final DateTime? date, due;
  final String? entryId;

  Map<String, dynamic> get params => {
    'p_action': action == PaymentAction.voidEntry ? 'void' : action.name,
    'p_amount': amount,
    'p_method': method?.name,
    'p_date': date == null ? null : formatKoreanDate(date!),
    'p_due': due == null ? null : formatKoreanDate(due!),
    'p_entry_id': entryId,
  };
}

class PaymentEntry {
  PaymentEntry.fromJson(Map<String, dynamic> row)
    : id = row['id'],
      receipt = row['receipt'],
      kind = PaymentAction.values.byName(row['kind']),
      amount = row['amount'],
      method = PayMethod.values.byName(row['method']),
      date = DateTime.parse(row['date']),
      voided = row['voided'];
  final String id;
  final String? receipt;
  final PaymentAction kind;
  final PayMethod method;
  final int amount;
  final DateTime date;
  final bool voided;
  bool get payment => kind == PaymentAction.pay;
  String get label => payment
      ? '결제'
      : kind == PaymentAction.full
      ? '전체 환불'
      : '환불';
}

class PaymentContract {
  PaymentContract.fromJson(Map<String, dynamic> row)
    : id = row['id'],
      memberId = row['member'],
      name = row['name'],
      revision = row['revision'],
      price = row['price'],
      sessions = row['sessions'],
      base = row['base'],
      start = DateTime.tryParse(row['start'] ?? ''),
      due = DateTime.tryParse(row['due'] ?? ''),
      archived = row['archived'],
      closed = row['closed'],
      paid = row['paid'],
      refunded = row['refunded'],
      contacts = [
        for (final item in row['contacts'] ?? []) PaymentContact.fromJson(item),
      ],
      entries = [
        for (final item in row['entries'] ?? []) PaymentEntry.fromJson(item),
      ] {
    // 목록 응답에는 거래가 없고, 상세 응답에서는 실제 거래 합계까지 대조한다.
    int sum(bool payment) => entries
        .where((e) => !e.voided && e.payment == payment)
        .fold<int>(0, (total, e) => total + e.amount);
    if (net < 0 ||
        paid > (base ?? 0) ||
        (closed && net != 0) ||
        (row['entries'] != null &&
            (sum(true) != paid || sum(false) != refunded))) {
      throw const FormatException('수납 합계가 일치하지 않습니다.');
    }
  }

  final String id, memberId, name, revision;
  final int? sessions, price, base;
  final DateTime? due, start;
  final bool archived, closed;
  final int paid, refunded;
  final List<PaymentEntry> entries;
  final List<PaymentContact> contacts;
  PaymentContact? get latestContact => contacts.firstOrNull;

  bool get unknown => !archived && base == null;
  int get net => paid - refunded;
  // 일부 환불은 청구액과 순수납을 똑같이 줄인다. 기존에 남은 미수금만 받도록 한다.
  int? get billed => closed
      ? 0
      : base == null
      ? null
      : base! - refunded;
  int get outstanding => archived || closed || base == null ? 0 : base! - paid;
  int? get payable => archived || closed
      ? 0
      : base == null
      ? price
      : outstanding;
  String get shortId => id.split('-').first;

  int available(PaymentEntry item) {
    if (!item.payment || item.voided) return 0;
    return entries
        .where((e) => !e.voided && e.receipt == item.id)
        .fold(item.amount, (sum, e) => sum - e.amount);
  }

  bool canVoid(PaymentEntry item) =>
      !archived &&
      !item.voided &&
      (!closed || item.kind == PaymentAction.full) &&
      (!item.payment || available(item) == item.amount);

  String state(DateTime today) {
    if (archived) return '보관';
    if (closed) return '전체 환불';
    if (unknown) return '수납 미확인';
    if (outstanding == 0) return '잔액 없음';
    if (due == null) return '미수 · 예정일 미정';
    if (due!.isBefore(today)) return '연체';
    if (due == today) return '오늘 예정';
    return '결제 예정';
  }
}

class MemberPayments {
  MemberPayments(this.contracts, this.today, {required this.sameName});
  final bool sameName;
  String get displayName =>
      sameName ? '$name  #${contracts.first.shortId}' : name;
  final List<PaymentContract> contracts;
  final DateTime today;
  String get id => contracts.first.memberId;
  String get name => contracts.first.name;
  late final int outstanding = contracts.fold<int>(
    0,
    (sum, c) => sum + c.outstanding,
  );
  late final int unknown = contracts.where((c) => c.unknown).length;
  late final int net = contracts.fold<int>(0, (sum, c) => sum + c.net);
  late final int overdue = contracts
      .where((c) => c.due?.isBefore(today) ?? false)
      .fold<int>(0, (sum, c) => sum + c.outstanding);
  late final dates =
      contracts
          .where((c) => c.outstanding > 0 && c.due != null)
          .map((c) => c.due!)
          .toList()
        ..sort();
  DateTime? get next => dates.firstOrNull;

  bool matches(PaymentFilter filter) => switch (filter) {
    PaymentFilter.all => true,
    PaymentFilter.overdue => overdue > 0,
    PaymentFilter.today => dates.contains(today),
    PaymentFilter.upcoming => dates.any((d) => d.isAfter(today)),
    PaymentFilter.open => outstanding > 0,
    PaymentFilter.unknown => unknown > 0,
  };
}

class PaymentBook {
  PaymentBook.fromJson(Map<String, dynamic> data)
    : today = DateTime.parse(data['today']) {
    // 동명이인은 분리하고, 갱신 계약을 여러 개 가진 회원은 한 번만 센다.
    final grouped = <String, List<PaymentContract>>{};
    for (final row in data['contracts']) {
      final c = PaymentContract.fromJson(row);
      (grouped[c.memberId] ??= []).add(c);
    }
    final names = <String, int>{};
    for (final group in grouped.values) {
      names.update(group.first.name, (n) => n + 1, ifAbsent: () => 1);
    }
    members =
        [
          for (final group in grouped.values)
            MemberPayments(
              group,
              today,
              sameName: names[group.first.name]! > 1,
            ),
        ]..sort((a, b) {
          final order = (a.next ?? DateTime(10000)).compareTo(
            b.next ?? DateTime(10000),
          );
          if (order != 0) return order;
          final byAmount = b.outstanding.compareTo(a.outstanding);
          return byAmount != 0 ? byAmount : a.name.compareTo(b.name);
        });
  }
  final DateTime today;
  late final List<MemberPayments> members;
  int get outstanding => members.fold(0, (sum, m) => sum + m.outstanding);
  int get overdue => members.fold(0, (sum, m) => sum + m.overdue);
  int get unconfirmed => members.fold(0, (sum, m) => sum + m.unknown);
}
