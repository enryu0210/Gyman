import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gyman/core/util/date_format_ko.dart';
import 'package:gyman/features/admin/reports/monthly_report.dart';
import 'package:gyman/features/admin/reports/report_repository.dart';
import 'package:gyman/features/admin/settlements/settlement_repository.dart';

import 'package:gyman/features/admin/reports/operating_expense.dart';
import 'expense_data.dart';
import 'role_data.dart';
import 'settlement_data.dart';

List<Override> monthlyReportData(SampleReport repo) => [
  ...adminData(),
  reportRepositoryProvider.overrideWithValue(repo),
  saveReportProvider.overrideWithValue(repo.save),
  settlementRepositoryProvider.overrideWithValue(repo.settlements),
];

// 월 정산 화면과 같은 가상 트레이너를 사용해 두 화면을 금액까지 대조할 수 있게 한다.
class SampleReport extends Fake implements ReportRepository {
  final settlements = SampleSettlement()..closed = true;
  final expenses = SampleExpenses();
  final otherExpenses = SampleExpenses();

  @override
  Future<void> saveExpense(MonthlyReport report, ExpenseChange change) async {
    (report.current ? expenses : otherExpenses).save(change);
  }

  bool fail = false,
      incomplete = false,
      missingPrice = false,
      zeroPrior = false,
      changed = false,
      empty = false;
  bool saveFailed = false, cancelled = false;
  int writes = 0;
  final months = <DateTime>[];
  Uint8List? file;
  String? fileName;
  String name = '강현우';

  Future<bool> save(String filename, Uint8List bytes) async {
    if (saveFailed) throw StateError('저장 위치 오류');
    if (cancelled) return false;
    file = bytes;
    fileName = filename;
    writes++;
    return true;
  }

  @override
  Future<MonthlyReport> load(DateTime month) async {
    months.add(month);
    if (fail) throw StateError('누락된 응답');
    final current = month == DateTime(2026, 12);
    final closed = !incomplete && !missingPrice && !empty;
    final through = current
        ? DateTime(2026, 12, 19)
        : DateTime(month.year, month.month + 1, 0);
    final revenue = current ? 2980000 : 2400000;
    final sales = [
      1480000,
      1920000,
      1700000,
      2150000,
      zeroPrior ? 0 : 2400000,
      revenue,
    ];
    return MonthlyReport.fromJson({
      'center': '그라운드짐 성수점',
      'expenses': (current ? expenses : otherExpenses).json,
      'recovery': current && !empty
          ? {
              'opening': 800000,
              'new': 400000,
              'contracts': 5,
              'recovered': 750000,
            }
          : {'opening': 0, 'new': 0, 'contracts': 0, 'recovered': 0},
      'collections': empty
          ? <String, dynamic>{}
          : {
              'card': {'paid': current ? 1950000 : 0, 'refunded': 120000},
              if (current) 'cash': {'paid': 250000, 'refunded': 0},
              if (current) 'transfer': {'paid': 600000, 'refunded': 0},
            },
      'month': formatKoreanDate(month),
      'through': formatKoreanDate(through),
      'current': current,
      'closed_at': closed
          ? '${formatKoreanDate(through)}T10:00:00+09:00'
          : null,
      'changed': changed,
      'need_rates': incomplete ? 1 : 0,
      'missing': missingPrice ? 1 : 0,
      'members': {
        'registered': empty ? 0 : 3,
        'new': empty ? 0 : 2,
        'ending': empty ? 0 : 2,
        'renewed': empty ? 0 : 1,
        'opening': empty ? 0 : 5,
        'lost': empty ? 0 : 1,
        'remaining': empty ? 0 : 6,
      },
      'trend': [
        for (final (i, amount) in sales.indexed)
          {
            'month': formatKoreanDate(
              DateTime(month.year, month.month + i - 5),
            ),
            'sales': empty ? 0 : amount,
            'closed': i == 5 ? closed : !empty,
            'unknown': missingPrice && i == 5 ? 1 : 0,
          },
      ],
      'trainers': [
        if (!empty) ...[
          {
            'name': name,
            'assigned': true,
            'sales': revenue - 800000,
            'unknown': missingPrice ? 1 : 0,
            'contracts': missingPrice ? 3 : 2,
            'lessons': 7,
            'incentive': missingPrice ? null : (revenue - 800000) ~/ 20,
            'teaching': 210000,
          },
          {
            'name': '한지우',
            'assigned': true,
            'sales': 800000,
            'unknown': 0,
            'contracts': 1,
            'lessons': 5,
            'incentive': incomplete ? null : 60000,
            'teaching': incomplete ? null : 125000,
          },
        ],
      ],
    });
  }
}
