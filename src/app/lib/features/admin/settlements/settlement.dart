import 'package:intl/intl.dart';

final _money = NumberFormat('#,##0', 'en_US');
String won(int value) => '${_money.format(value)}원';
String monthLabel(DateTime month) => '${month.year}년 ${month.month}월';

// 소수점 아래 두 자리까지 문자열로 변환해 실수 연산에 따른 1원 차이를 막는다.
String rateLabel(int bps) {
  final digits = (bps % 100)
      .toString()
      .padLeft(2, '0')
      .replaceFirst(RegExp(r'0+$'), '');
  return digits.isEmpty ? '${bps ~/ 100}' : '${bps ~/ 100}.$digits';
}

int? parseRate(String text) {
  final input = text.trim();
  if (!RegExp(r'^\d{1,3}(\.\d{1,2})?$').hasMatch(input)) return null;
  final parts = input.split('.');
  final bps =
      int.parse(parts.first) * 100 +
      (parts.length == 1 ? 0 : int.parse(parts.last.padRight(2, '0')));
  return bps <= 10000 ? bps : null;
}

int? parseWon(String text) {
  final input = text.trim();
  if (!RegExp(r'^(\d{1,10}|\d{1,3}(,\d{3})+)$').hasMatch(input)) return null;
  final value = int.tryParse(input.replaceAll(',', ''));
  return value != null && value <= 2147483647 ? value : null;
}

typedef Rates = ({int bps, int fee});
typedef Correction = ({String trainerId, int? price});

class TrainerEarnings {
  final String id;
  final String name;
  final bool inactive;
  final int sales;
  final int contracts;
  final int lessons;
  final int? bps;
  final int? fee;
  final DateTime? starts;
  final int? incentive;
  final int? teaching;

  TrainerEarnings.fromJson(Map<String, dynamic> row)
    : id = row['id'] as String,
      name = row['name'] as String,
      inactive = row['inactive'] as bool,
      sales = row['sales'] as int,
      contracts = row['contracts'] as int,
      lessons = row['lessons'] as int,
      bps = row['bps'] as int?,
      fee = row['fee'] as int?,
      starts = DateTime.tryParse(row['starts'] as String? ?? ''),
      incentive = row['incentive'] as int?,
      teaching = row['teaching'] as int?;

  bool get hasActivity => contracts + lessons > 0;
  int? get total =>
      incentive == null || teaching == null ? null : incentive! + teaching!;
}

class SettlementItem {
  final String id;
  final String kind;
  final String member;
  final String? trainerId;
  final DateTime date;
  final int? price;
  final bool adjusted;

  SettlementItem.fromJson(Map<String, dynamic> row)
    : id = row['id'] as String,
      kind = row['kind'] as String,
      member = row['member'] as String,
      trainerId = row['trainer_id'] as String?,
      date = DateTime.parse(row['earned_at'] as String),
      price = row['price'] as int?,
      adjusted = row['adjusted'] as bool;

  bool get sale => kind == 'sale';
  String get role => sale ? '판매자' : '진행자';
  bool get missing => trainerId == null || (sale && price == null);
}

class Settlement {
  final DateTime month;
  final String revision;
  final DateTime? closedAt;
  final bool changed;
  final int sales;
  final int lessons;
  final int total;
  final int missing;
  final int needRates;
  final List<TrainerEarnings> trainers;
  final List<SettlementItem> items;

  Settlement.fromJson(this.month, Map<String, dynamic> data)
    : revision = data['revision'] as String,
      closedAt = DateTime.tryParse(
        data['closed_at'] as String? ?? '',
      )?.toUtc().add(const Duration(hours: 9)),
      changed = data['changed'] as bool,
      sales = data['sales'] as int,
      lessons = data['lessons'] as int,
      total = data['total'] as int,
      missing = data['missing'] as int,
      needRates = data['need_rates'] as int,
      trainers = [
        for (final t in data['trainers'] as List) TrainerEarnings.fromJson(t),
      ],
      items = [
        for (final i in data['items'] as List) SettlementItem.fromJson(i),
      ];

  bool get closed => closedAt != null;
  bool get ready => items.isNotEmpty && missing == 0 && needRates == 0;
  late final trainerNames = {for (final t in trainers) t.id: t.name};
}
