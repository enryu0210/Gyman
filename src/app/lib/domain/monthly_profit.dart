/// 매출에서 정산 비용과 추가 운영비를 한 번씩 차감한다.
/// 기본급은 고정비에, 판매 인센티브와 완료 수업료는 정산 비용에 이미 포함된다.
class MonthlyProfit {
  const MonthlyProfit({
    required this.sales,
    required this.settlement,
    required this.fixed,
    required this.otherVariable,
  });

  final int sales;
  final int? settlement, fixed, otherVariable;

  bool get ready =>
      settlement != null && fixed != null && otherVariable != null;
  int? get variable => ready ? settlement! + otherVariable! : null;
  int? get totalCost => ready ? fixed! + variable! : null;
  int? get profit => ready ? sales - totalCost! : null;
  double? get margin => ready && sales > 0 ? profit! / sales : null;

  // 같은 변동비율이 유지된다는 가정이다. 매출이 없거나 공헌이익이 양수가 아니면
  // 비율로 목표 매출을 추정할 수 없으므로 임의의 0원을 반환하지 않는다.
  int? get breakEven {
    if (!ready || sales <= 0 || sales <= variable!) return null;
    // 큰 금액을 곱해도 정수 범위를 넘지 않도록 하고 1원 미만은 올림한다.
    final contribution = BigInt.from(sales - variable!);
    final numerator = BigInt.from(fixed!) * BigInt.from(sales);
    final value = (numerator + contribution - BigInt.one) ~/ contribution;
    return value <= BigInt.from(9007199254740991) ? value.toInt() : null;
  }

  String? get blocked {
    if (settlement == null) return '정산 기준과 담당자·금액을 확인해 주세요.';
    if (fixed == null || otherVariable == null) {
      return '운영비를 등록하거나 0원을 확인해 주세요.';
    }
    return null;
  }

  String? get breakEvenNote {
    if (!ready) return blocked;
    if (sales == 0) return '매출이 없어 변동비율을 계산할 수 없습니다.';
    if (sales <= variable!) return '변동비가 매출 이상이라 손익분기점을 추정할 수 없습니다.';
    if (breakEven == null) return '손익분기 매출이 표시 범위를 초과합니다.';
    return null;
  }
}
