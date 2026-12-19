import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gyman/domain/models/enums.dart';
import 'package:gyman/features/admin/settlements/settlement_repository.dart';
import 'package:gyman/features/settlements/appeal_repository.dart';
import 'package:gyman/features/settlements/statement.dart';

import '../redesign_samples.dart';
import 'role_data.dart';
import 'settlement_data.dart';
import 'trainer_data.dart';

List<Override> personalData(SampleAppeals repo) => [
  ...samples(role: UserRole.trainer),
  ...trainerData(),
  appealRepositoryProvider.overrideWithValue(repo),
];

List<Override> inboxData(SampleAppeals repo) => [
  ...adminData(appeals: repo),
  settlementRepositoryProvider.overrideWithValue(repo.center),
];

const sampleReason = '12월 17일 판매 인센티브율이 5%로 적용됐습니다. 이번 달 기준을 확인해 주세요.';
const sampleAnswer = '12월 계약 기준은 5%입니다. 변경된 6%는 1월 등록 계약부터 적용됩니다.';

// 같은 확정본으로 양쪽 화면을 재현하되 개인 응답에서는 회원 정보와 다른 트레이너를 제거한다.
class SampleAppeals extends Fake implements AppealRepository {
  final center = SampleSettlement()..closed = true;
  bool fail = false, empty = false, withdrawn = false, loseResponse = false;
  String? reason, reply;
  int? itemIndex;
  String? submitted;
  final closed = '2026-12-19T10:00:00+09:00';
  final months = <DateTime?>[];

  Future<List<Map<String, dynamic>>> _items() async {
    final report = await center.read(DateTime(2026, 12));
    return [
      for (final row in report.items.where((i) => i.trainerId == 'a'))
        {
          'earned_at': row.date.toIso8601String(),
          'price': row.price,
          'kind': row.kind,
          'adjusted': row.adjusted,
        },
    ];
  }

  Future<Map<String, dynamic>> _appeal({bool manager = false}) async => {
    'id': 'appeal',
    'month': '2026-12-01',
    'closed_at': closed,
    'withdrawn': withdrawn,
    if (manager) 'trainer': '강현우',
    'item': itemIndex == null ? null : (await _items())[itemIndex!],
    'reason': reason,
    'created_at': '2026-12-19T10:25:00+09:00',
    'answer': reply,
    'answered_at': reply == null ? null : '2026-12-19T11:40:00+09:00',
  };

  @override
  Future<StatementHistory> read(DateTime? month) async {
    months.add(month);
    if (fail) throw StateError('테스트 조회 실패');
    final previous = month?.month == 11;
    return StatementHistory.fromJson({
      'months': empty ? [] : ['2026-12-01', '2026-11-01'],
      'month': empty
          ? null
          : previous
          ? '2026-11-01'
          : '2026-12-01',
      'statement': empty || (!previous && withdrawn)
          ? null
          : {
              'id': previous ? 'old' : 'current',
              'closed_at': previous ? '2026-11-30T20:00:00+09:00' : closed,
              'sales': previous ? 0 : 2180000,
              'contracts': previous ? 0 : 2,
              'lessons': previous ? 0 : 7,
              'bps': previous ? null : 500,
              'fee': previous ? null : 30000,
              'incentive': previous ? null : 109000,
              'teaching': previous ? null : 210000,
              'items': previous ? [] : await _items(),
            },
      'appeals': [if (!previous && reason != null) await _appeal()],
    });
  }

  @override
  Future<void> submit(String closingId, int? index, String message) async {
    submitted = closingId;
    itemIndex = index;
    reason = message;
    reply = null;
    if (loseResponse) throw StateError('접수 응답 유실');
  }

  @override
  Future<int> count(String center) async =>
      reason != null && reply == null ? 1 : 0;
  @override
  Future<List<SettlementAppeal>> inbox(String center) async => [
    if (reason != null) SettlementAppeal.fromJson(await _appeal(manager: true)),
  ];
  @override
  Future<void> answer(String center, String id, String answer) async {
    if (center != 'studio' || id != 'appeal') throw StateError('잘못된 답변 대상');
    reply = answer;
  }
}
