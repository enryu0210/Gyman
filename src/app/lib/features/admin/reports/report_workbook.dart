import 'dart:typed_data';

import '../../../core/util/date_format_ko.dart';
import '../settlements/settlement.dart';
import 'monthly_report.dart';
import 'xlsx_writer.dart';

String reportFilename(DateTime month) =>
    'Gyman_월별경영리포트_${formatKoreanDate(month).substring(0, 7)}.xlsx';

Uint8List buildReportWorkbook(MonthlyReport report) {
  final r = report;
  final p = r.profit;
  final expenses = r.expenses;
  List<Cell> header(List<String> labels) => [
    for (final label in labels) cell(label, CellStyle.header),
  ];
  List<Cell> title(String text) => [
    cell('${r.center}  ·  ${monthLabel(r.month)}  $text', CellStyle.title),
  ];
  List<Cell> note(String text) => [cell(text, CellStyle.note)];
  Cell money(int? value) =>
      value == null ? cell('계산 보류') : cell(value, CellStyle.won);
  Cell count(int n) => cell(n, CellStyle.count);
  Cell rate(double? value) =>
      value == null ? cell('—') : cell(value, CellStyle.percent);
  List<Cell> metric(String name, Cell value, String basis) => [
    cell(name),
    value,
    cell(basis),
  ];

  return encodeWorkbook([
    ReportSheet(
      '월간 요약',
      [24, 24, 75],
      [
        title('경영 리포트'),
        note('${r.period}  ·  ${r.state}  ·  금액 단위 원'),
        if (r.warning != null) note(r.warning!),
        header(['항목', '값', '집계 기준']),
        metric(
          r.trend.last.unknown > 0 ? '확인된 매출' : '계약 매출',
          money(r.sales),
          '등록 월 기준 · 판매 ${r.contracts}건 · 완료 수업 ${r.lessons}회',
        ),
        metric('전월 매출', money(r.previous), r.trend[4].state),
        metric('전월 대비 증감액', money(r.difference), '선택 월 매출에서 전월 전체 매출 차감'),
        metric('전월 대비 증감률', rate(r.growth), r.movement),
        metric('판매 인센티브', money(r.incentive), '트레이너별 인센티브 합계'),
        metric('수업료', money(r.teaching), '완료 수업 기준'),
        metric('정산 비용', money(r.cost), '판매 인센티브 + 수업료'),
        metric(
          '잔여 매출',
          r.balance == null
              ? money(null)
              : cell(r.balance, CellStyle.highlight),
          '매출 − 정산 비용 · 기본급, 임대료, 세금 등 제외',
        ),
        header(['실제 수납', '금액', '기록한 거래일 기준']),
        metric('결제액', money(r.collections.paid), '결제일 기준 · 취소 기록 제외'),
        metric('환불액', money(r.collections.refunded), '환불일 기준 · 원결제 수단으로 집계'),
        metric('순수납액', money(r.collections.net), '결제액 − 환불액'),
        metric(
          '순수납 − 계약 매출',
          money(r.collectionDifference),
          '계약 등록 월과 수납 월이 다를 수 있어 미수금과 구분',
        ),
        for (final item in r.collections.methods.entries) ...[
          metric('${item.key.label} 결제', money(item.value.paid), '결제일 기준'),
          metric('${item.key.label} 환불', money(item.value.refunded), '환불일 기준'),
        ],
        header(['미수금 회수', '금액·비율', '확인된 계약 기준']),
        metric('월초 이월 미수금', money(r.recovery.opening), '전월 말 기준 미수 잔액'),
        metric(
          '신규 미수금',
          money(r.recovery.added),
          '이달 처음 확인한 청구액 중 첫 거래 후 남은 금액',
        ),
        metric(
          '회수 대상액',
          money(r.recovery.target),
          '이월 + 신규 · ${r.recovery.contracts}건',
        ),
        metric(
          '미수금 회수액',
          money(r.recovery.recovered),
          '계약별 한도 내 실제 결제액 · 해당 결제의 당월 환불과 기록 취소 제외',
        ),
        metric(
          '미수금 회수율',
          rate(r.recovery.ratio),
          '회수액 ÷ 회수 대상액 · 대상이 없는 달은 — 로 표시',
        ),
        header(['회원 지표', '비율', '인원과 기준']),
        for (final m in r.rates)
          metric(
            m.label,
            rate(m.ratio),
            '${m.part}명 / ${m.base}명 · ${m.explanation}',
          ),
        metric('계약 보유 회원', count(r.remaining), '집계일 종료 기준 · 선등록 포함'),
        note('회원 지표는 현재 계약과 차감 이력으로 복원합니다. 인원은 중복을 제외하며 대상이 없는 비율은 — 로 표시합니다.'),
        header(['손익', '금액·비율', '계산 기준']),
        metric(
          '운영비',
          money(expenses.entered ? expenses.total : null),
          expenses.state,
        ),
        metric('고정비', money(p.fixed), '트레이너 기본급 포함'),
        metric('변동비', money(p.variable), '운영비 중 변동비와 정산 비용의 합'),
        metric(
          '예상 영업이익',
          p.profit == null ? money(null) : cell(p.profit, CellStyle.highlight),
          p.blocked ?? '계약 매출 − 정산 비용 − 입력한 운영비',
        ),
        metric('영업이익률', rate(p.margin), '예상 영업이익 ÷ 계약 매출'),
        metric(
          '손익분기 매출',
          p.breakEven == null ? cell('산출 불가') : money(p.breakEven),
          p.breakEvenNote ?? '고정비 ÷ (1 − 변동비 ÷ 매출) · 원 미만 올림',
        ),
        note('입력한 달에 장비 구입비를 전액 반영합니다. 이달의 매출 대비 변동비 비율이 유지된다고 가정합니다.'),
      ],
    ),
    ReportSheet(
      '매출 추이',
      [21, 25, 22, 22, 23],
      [
        title('최근 6개월 매출'),
        note('월별 계약 매출입니다. 판매액이 누락된 달은 확인된 금액만 표시하고 증감을 계산하지 않습니다.'),
        header(['등록 월', '계약 매출', '전월 대비 증감액', '전월 대비 증감률', '집계 상태']),
        for (final (i, m) in r.trend.indexed)
          _trendRow(m, i == 0 ? null : r.trend[i - 1]),
      ],
      filterRow: 3,
    ),
    ReportSheet(
      '트레이너별',
      [24, 14, 21, 14, 21, 21, 21, 22, 26],
      [
        title('트레이너별 실적과 비용'),
        note(
          '${r.period}  ·  ${r.state}  ·  판매자와 수업 진행자를 구분하며 실적이 있는 경우에만 표시합니다.',
        ),
        header([
          '트레이너',
          '판매 건수',
          '계약 매출',
          '완료 횟수',
          '인센티브',
          '수업료',
          '정산 비용',
          '잔여 매출',
          '상태',
        ]),
        for (final t in r.trainers)
          [
            cell(t.name),
            count(t.contracts),
            money(t.sales),
            count(t.lessons),
            money(t.incentive),
            money(t.teaching),
            money(t.cost),
            money(t.balance),
            cell(t.issue ?? (r.closed ? '확정' : '예상')),
          ],
      ],
      filterRow: 3,
    ),
    ReportSheet(
      '운영비 내역',
      [15, 24, 48, 23, 18],
      [
        title('운영비 내역'),
        note(
          '${expenses.state} · 기본급은 고정비에 포함합니다. 인센티브와 수업료는 월간 요약의 정산 비용에만 집계합니다.',
        ),
        [
          cell('기본급'),
          money(expenses.entered ? expenses.salaries : null),
          cell('고정비와 변동비를 합한 운영비'),
          money(expenses.entered ? expenses.total : null),
          cell(expenses.state),
        ],
        header(['구분', '비용 분류', '항목 이름', '월 비용', '입력 방식']),
        for (final entry in expenses.entries)
          [
            cell(entry.kind),
            cell(entry.category.label),
            cell(entry.title),
            money(entry.amount),
            cell(entry.copied ? '전월 복사' : '직접 입력'),
          ],
      ],
      filterRow: 4,
    ),
  ]);
}

List<Cell> _trendRow(MonthlySales row, MonthlySales? before) {
  final change = before == null || row.unknown > 0 || before.unknown > 0
      ? null
      : row.sales - before.sales;
  return [
    cell(monthLabel(row.month)),
    cell(row.sales, CellStyle.won),
    cell(change, CellStyle.won),
    cell(
      change == null || before!.sales == 0 ? null : change / before.sales,
      CellStyle.percent,
    ),
    cell(row.state),
  ];
}
