import 'dart:convert';

import '../../../core/util/date_format_ko.dart';
import '../../../domain/monthly_profit.dart';
import '../payments/member_payment.dart';
import 'operating_expense.dart';
import '../settlements/settlement.dart';

int _count(dynamic value) => (value as num).toInt();
String percent(double value) => '${(100 * value).toStringAsFixed(1)}%';

class MemberRate {
  const MemberRate(this.label, this.part, this.base, this.explanation);
  final String label, explanation;
  final int part, base;
  // 대상이 없는 달과 대상자가 모두 이탈하거나 한 명도 재등록하지 않은 달을 구분한다.
  double? get ratio => base == 0 ? null : part / base;
  String get display => ratio == null ? '대상 없음' : percent(ratio!);
}

class MonthlySales {
  final DateTime month;
  final int sales, unknown;
  final bool closed;
  MonthlySales.fromJson(Map<String, dynamic> data)
    : month = DateTime.parse(data['month']),
      sales = _count(data['sales']),
      unknown = _count(data['unknown']),
      closed = data['closed'] as bool;

  String get state => unknown > 0
      ? '판매액 미입력 $unknown건'
      : closed
      ? '확정'
      : '미확정';
}

class TrainerResult {
  final String name;
  final int sales, contracts, lessons, unknown;
  final bool assigned;
  final int? incentive, teaching;
  TrainerResult.fromJson(Map<String, dynamic> row)
    : name = row['name'] as String,
      assigned = row['assigned'] as bool,
      sales = _count(row['sales']),
      contracts = _count(row['contracts']),
      lessons = _count(row['lessons']),
      unknown = _count(row['unknown']),
      incentive = (row['incentive'] as num?)?.toInt(),
      teaching = (row['teaching'] as num?)?.toInt();

  int? get cost =>
      incentive == null || teaching == null ? null : incentive! + teaching!;
  int? get balance => cost == null ? null : sales - cost!;
  String? get issue => !assigned
      ? '담당자 확인'
      : unknown > 0
      ? '판매액 미입력 $unknown건'
      : cost == null
      ? '정산 기준 미설정'
      : null;
}

// 계약 등록 월과 수납 월은 서로 다를 수 있어 월별 순수납을 미수금 계산에 쓰지 않는다.
class CollectionTotals {
  CollectionTotals(Map<String, dynamic> data)
    : methods = {
        for (final method in PayMethod.values)
          method: (
            paid: _count(data[method.name]?['paid'] ?? 0),
            refunded: _count(data[method.name]?['refunded'] ?? 0),
          ),
      } {
    if (data.keys.any((key) => !methods.keys.any((m) => m.name == key))) {
      throw const FormatException('알 수 없는 수납 수단입니다.');
    }
  }
  final Map<PayMethod, ({int paid, int refunded})> methods;
  int get paid => methods.values.fold(0, (sum, m) => sum + m.paid);
  int get refunded => methods.values.fold(0, (sum, m) => sum + m.refunded);
  int get net => paid - refunded;
}

class MonthlyRecovery {
  MonthlyRecovery.fromJson(Map<String, dynamic> data)
    : opening = _count(data['opening']),
      added = _count(data['new']),
      contracts = _count(data['contracts']),
      recovered = _count(data['recovered']) {
    // 분모가 없는 달을 0%로 표시하면 미수금을 전혀 회수하지 못한 달과 구분되지 않는다.
    if (opening < 0 ||
        added < 0 ||
        recovered < 0 ||
        recovered > target ||
        contracts < 0 ||
        (target == 0) != (contracts == 0)) {
      throw const FormatException('회수 대상 금액과 회수액을 확인해 주세요.');
    }
  }
  final int opening, added, contracts, recovered;
  int get target => opening + added;
  double? get ratio => target == 0 ? null : recovered / target;
  String get label => ratio == null ? '대상 없음' : percent(ratio!);
}

class MonthlyReport {
  final String center;
  final DateTime month, through;
  final bool current, closed, changed;
  final int missing, needRates, remaining;
  final List<MemberRate> rates;
  final List<MonthlySales> trend;
  final List<TrainerResult> trainers;
  final ExpenseBook expenses;
  final CollectionTotals collections;
  final MonthlyRecovery recovery;
  int? get collectionDifference =>
      trend.last.unknown > 0 ? null : collections.net - sales;
  late final profit = MonthlyProfit(
    sales: sales,
    settlement: cost,
    fixed: expenses.entered ? expenses.fixed : null,
    otherVariable: expenses.entered ? expenses.variable : null,
  );
  // 저장 직전 다시 받은 응답을 화면과 비교한다. 서버에서 받은 집계값만 포함한다.
  final String revision;

  MonthlyReport.fromJson(Map<String, dynamic> data)
    : center = data['center'] as String,
      month = DateTime.parse(data['month']),
      through = DateTime.parse(data['through']),
      current = data['current'] as bool,
      changed = data['changed'] as bool,
      closed = data['closed_at'] != null,
      missing = _count(data['missing']),
      needRates = _count(data['need_rates']),
      remaining = _count(data['members']['remaining']),
      expenses = ExpenseBook.fromJson(data['expenses']),
      collections = CollectionTotals(data['collections']),
      recovery = MonthlyRecovery.fromJson(data['recovery']),
      rates = _rates(data['members']),
      trend = [
        for (final row in data['trend'] as List) MonthlySales.fromJson(row),
      ],
      trainers = [
        for (final row in data['trainers'] as List) TrainerResult.fromJson(row),
      ],
      revision = jsonEncode(data) {
    // 매출 합계가 서로 다른 보고서가 파일로 유통되는 것을 막는다.
    if (trend.length != 6 ||
        trend.last.month != month ||
        trend.last.closed != closed ||
        trainers.fold<int>(0, (sum, t) => sum + t.sales) != sales) {
      throw const FormatException('월별 매출 합계가 일치하지 않습니다.');
    }
  }

  static List<MemberRate> _rates(Map<String, dynamic> m) => [
    MemberRate(
      '신규 등록률',
      _count(m['new']),
      _count(m['registered']),
      '이달 등록한 회원 중 첫 계약을 등록한 회원',
    ),
    MemberRate(
      '재등록률',
      _count(m['renewed']),
      _count(m['ending']),
      '만료·소진 회원 중 후속 계약을 등록한 회원',
    ),
    MemberRate(
      '이탈률',
      _count(m['lost']),
      _count(m['opening']),
      '월초 계약 보유자 중 집계일 기준으로 남은 계약이 없는 회원',
    ),
  ];

  int get sales => trend.last.sales;
  int get previous => trend[trend.length - 2].sales;
  bool get comparable =>
      trend.last.unknown == 0 && trend[trend.length - 2].unknown == 0;
  int? get difference => comparable ? sales - previous : null;
  double? get growth =>
      !comparable || previous == 0 ? null : (sales - previous) / previous;
  String get movement {
    if (!comparable) return '판매액 누락으로 비교 보류';
    if (previous == 0) return '전월 0원 · 증감률 계산 불가';
    if (sales == previous) return '전월과 동일';
    final sign = sales > previous ? '+' : '−';
    final basis = current ? '전월 전체 대비' : '전월 대비';
    return '$basis $sign${won(difference!.abs())}  ($sign${percent(growth!.abs())})';
  }

  bool get complete =>
      missing == 0 && needRates == 0 && trainers.every((t) => t.cost != null);
  int get contracts => trainers.fold(0, (s, t) => s + t.contracts);
  int get lessons => trainers.fold(0, (s, t) => s + t.lessons);
  int? get incentive =>
      complete ? trainers.fold<int>(0, (s, t) => s + t.incentive!) : null;
  int? get teaching =>
      complete ? trainers.fold<int>(0, (s, t) => s + t.teaching!) : null;
  int? get cost => complete ? incentive! + teaching! : null;
  int? get balance => complete ? sales - cost! : null;
  String get state => closed
      ? '정산 확정'
      : !complete
      ? '확인 필요'
      : trainers.isEmpty
      ? '실적 없음'
      : '예상 정산';
  String get period =>
      '${formatKoreanDate(month)} ~ ${formatKoreanDate(through)}${current ? ' · 진행 중' : ''}';
  String? get warning {
    if (changed) return '확정 이후 원본 내역이 변경됐습니다. 매출과 비용은 확정본을 사용합니다.';
    if (complete) return null;
    return [
      if (missing > 0) '담당자·금액 확인 $missing건',
      if (needRates > 0) '기준 미설정 $needRates명',
      '정산 보완 후 비용과 잔여 매출을 계산합니다.',
    ].join(' · ');
  }
}
