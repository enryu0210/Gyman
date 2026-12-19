import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gyman/features/admin/settlements/settlement.dart';
import 'package:gyman/features/admin/settlements/settlement_repository.dart';

import 'role_data.dart';

List<Override> settlementData(SampleSettlement repo) => [
  ...adminData(),
  settlementRepositoryProvider.overrideWithValue(repo),
];

// 가상의 계약과 수업을 별개로 생성해 판매자와 진행자가 달라도 금액을 검산할 수 있게 한다.
class SampleSettlement extends Fake implements SettlementRepository {
  final rates = <String, Rates>{
    'a': (bps: 500, fee: 30000),
    'b': (bps: 750, fee: 25000),
  };
  final changes = <String, Correction>{};
  final months = <DateTime>[];
  bool closed = false;
  bool changed = false;
  bool unknown = false;
  bool fail = false;
  int writes = 0;

  @override
  Future<Settlement> read(DateTime month) async {
    months.add(month);
    if (fail) throw StateError('테스트용 조회 오류');
    final rows = <Map<String, dynamic>>[];
    void add(
      String id,
      String kind,
      String member,
      int day,
      String? trainer, {
      int? price,
    }) {
      final edit = changes[id];
      rows.add({
        'id': id,
        'kind': kind,
        'member': member,
        'earned_at': DateTime(
          2026,
          12,
          day,
          kind == 'sale' ? 11 : 14,
        ).toIso8601String(),
        'trainer_id': edit?.trainerId ?? trainer,
        'price': edit?.price ?? price,
        'adjusted': edit != null,
      });
    }

    if (month.month == 12 && month.year == 2026) {
      add('lesson', 'lesson', '김도윤', 18, unknown ? null : 'b');
      add('sale', 'sale', '김도윤', 17, 'a', price: 1200000);
      add('sale2', 'sale', '박수진', 15, 'b', price: 800000);
      add('sale3', 'sale', '이서윤', 13, 'a', price: 980000);
      for (var i = 0; i < 11; i++) {
        add(
          'class-$i',
          'lesson',
          i.isEven ? '정유진' : '이서윤',
          12 - i,
          i < 7 ? 'a' : 'b',
        );
      }
    }
    final trainers = <Map<String, dynamic>>[];
    int total = 0, needRates = 0;
    for (final (id, name) in [('a', '강현우'), ('b', '한지우')]) {
      final items = rows.where((r) => r['trainer_id'] == id);
      final sales = items.where((r) => r['kind'] == 'sale');
      final amount = sales.fold<int>(0, (sum, r) => sum + (r['price'] as int));
      final lessons = items.length - sales.length;
      final rate = rates[id];
      if (rate == null && items.isNotEmpty) needRates++;
      final incentive = rate == null ? null : amount * rate.bps ~/ 10000;
      final teaching = rate == null ? null : lessons * rate.fee;
      total += (incentive ?? 0) + (teaching ?? 0);
      trainers.add({
        'id': id,
        'name': name,
        'inactive': false,
        'sales': amount,
        'contracts': sales.length,
        'lessons': lessons,
        'bps': rate?.bps,
        'fee': rate?.fee,
        'starts': rate == null ? null : '2026-12-01',
        'incentive': incentive,
        'teaching': teaching,
      });
    }
    return Settlement.fromJson(month, {
      'items': rows,
      'trainers': trainers,
      'total': total,
      'need_rates': needRates,
      'changed': changed,
      'missing': rows.where((r) => r['trainer_id'] == null).length,
      'sales': rows.isEmpty ? 0 : 2980000,
      'lessons': rows.where((r) => r['kind'] == 'lesson').length,
      'closed_at': closed ? '2026-12-19T10:00:00+09:00' : null,
      'revision': 'test-$writes',
    });
  }

  @override
  Future<void> setRates(Settlement report, String id, Rates value) async {
    rates[id] = value;
    writes++;
  }

  @override
  Future<void> correct(
    Settlement report,
    SettlementItem item,
    Correction change,
  ) async {
    changes[item.id] = change;
    writes++;
  }

  @override
  Future<void> setClosed(Settlement report, bool value) async {
    closed = value;
    writes++;
  }
}
