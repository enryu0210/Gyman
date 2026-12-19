import '../../core/util/date_format_ko.dart';
import '../admin/settlements/settlement.dart';

// 확정·접수 시각은 절대 시점이다. 수업 일시는 이미 앱에서 보던 현지 시각이므로 별도 변환하지 않는다.
DateTime _korea(String iso) =>
    DateTime.parse(iso).toUtc().add(const Duration(hours: 9));

class StatementLine {
  final DateTime date;
  final int? price;
  final bool adjusted;
  bool get sale => price != null;
  String get title => sale ? '판매 · ${won(price!)}' : '완료 수업';
  String get time => '${formatKoreanDate(date)} ${formatHm(date)}';

  StatementLine.fromJson(Map<String, dynamic> row)
    : date = DateTime.parse(row['earned_at'] as String),
      price = row['price'] as int?,
      adjusted = row['adjusted'] as bool;
}

class PersonalStatement {
  final String id;
  final DateTime closedAt;
  final int sales, contracts, lessons, incentive, teaching;
  final int? bps, fee;
  final List<StatementLine> items;
  int get total => incentive + teaching;

  PersonalStatement.fromJson(Map<String, dynamic> row)
    : id = row['id'] as String,
      closedAt = _korea(row['closed_at'] as String),
      sales = row['sales'] as int,
      contracts = row['contracts'] as int,
      lessons = row['lessons'] as int,
      bps = row['bps'] as int?,
      fee = row['fee'] as int?,
      // 실적이 없는 트레이너도 누락된 수업을 신고할 수 있어 기준이 없을 수 있다.
      incentive = row['incentive'] as int? ?? 0,
      teaching = row['teaching'] as int? ?? 0,
      items = [
        for (final item in row['items'] as List) StatementLine.fromJson(item),
      ];
}

class SettlementAppeal {
  final String id, reason;
  final String? trainer, answer;
  final DateTime month, closedAt, createdAt;
  final DateTime? answeredAt;
  final bool withdrawn;
  final StatementLine? item;
  bool get pending => answer == null;

  SettlementAppeal.fromJson(Map<String, dynamic> row)
    : id = row['id'] as String,
      month = DateTime.parse(row['month'] as String),
      closedAt = _korea(row['closed_at'] as String),
      trainer = row['trainer'] as String?,
      withdrawn = row['withdrawn'] as bool,
      item = row['item'] == null ? null : StatementLine.fromJson(row['item']),
      reason = row['reason'] as String,
      createdAt = _korea(row['created_at'] as String),
      answer = row['answer'] as String?,
      answeredAt = row['answered_at'] == null
          ? null
          : _korea(row['answered_at']);
}

class StatementHistory {
  final List<DateTime> months;
  final DateTime? month;
  final PersonalStatement? statement;
  final List<SettlementAppeal> appeals;

  // 재확정 전의 미처리 이의는 새 확정본의 접수를 막지 않는다.
  bool get awaitingReply => appeals.any((a) => !a.withdrawn && a.pending);

  StatementHistory.fromJson(Map<String, dynamic> row)
    : months = [for (final date in row['months'] as List) DateTime.parse(date)],
      month = DateTime.tryParse(row['month'] as String? ?? ''),
      statement = row['statement'] == null
          ? null
          : PersonalStatement.fromJson(row['statement']),
      appeals = [
        for (final entry in row['appeals'] as List)
          SettlementAppeal.fromJson(entry),
      ];
}
