/// 트레이너는 담당 회원의 전용 메모까지 읽는다. 회원용 조회와 권한 경로를
/// 분리해 전용 메모가 회원에게 전달되지 않게 한다. 0051 마이그레이션 참고.
library;

import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../domain/models/member_condition.dart';

class MemberConditionRepository {
  final SupabaseClient _client;
  MemberConditionRepository(this._client);

  static const _table = 'member_conditions';

  /// PG unique_violation SQLSTATE — 같은 회원에 같은 제약이 이미 활성일 때.
  static const _uniqueViolation = '23505';

  /// 회원 1명의 제약 전체(해제된 이력 포함).
  ///
  /// 정렬: 활성 먼저 → 최근 등록 먼저. 트레이너가 "지금 유효한 것"을 먼저 보게 한다.
  /// 서버에서 담당 계약과 인수인계 여부를 확인하고 전용 메모를 포함한다.
  Future<List<MemberCondition>> listForMember(String memberId) async {
    final rows = await _client.rpc(
      'trainer_member_conditions',
      params: {'p_member_id': memberId},
    );
    return (rows as List)
        .cast<Map<String, dynamic>>()
        .map(MemberCondition.fromRow)
        .toList(growable: false);
  }

  /// 제약 1건 등록. recorded_by 는 호출(컨트롤러)이 현재 트레이너 user_id 로 주입.
  /// 반환: 생성된 행 id.
  ///
  /// 같은 회원에 같은 코드가 이미 활성이면 DB 부분 유니크 인덱스에 걸린다 →
  /// 원문 PG 에러 대신 사람이 읽을 수 있는 메시지로 바꿔 던진다.
  Future<String> add({
    required MemberCondition condition,
    required String recordedBy,
  }) async {
    final payload = condition.toInsertPayload()..['recorded_by'] = recordedBy;
    try {
      final row =
          await _client.from(_table).insert(payload).select('id').single();
      return row['id'] as String;
    } on PostgrestException catch (e) {
      if (e.code == _uniqueViolation) {
        throw StateError('이미 등록된 항목입니다. 기존 항목을 수정하거나 해제 후 다시 등록해 주세요.');
      }
      rethrow;
    }
  }

  /// 제약 해제/재적용 — 삭제 대신 active 토글로 이력을 남긴다.
  ///
  /// 재적용(active=true) 시 같은 코드가 이미 활성이면 유니크 인덱스에 걸리므로
  /// [add] 와 같은 방식으로 메시지를 바꿔 던진다.
  Future<void> setActive({required String id, required bool active}) async {
    try {
      await _client.from(_table).update({'active': active}).eq('id', id);
    } on PostgrestException catch (e) {
      if (e.code == _uniqueViolation) {
        throw StateError('같은 항목이 이미 적용 중입니다. 기존 항목을 먼저 해제해 주세요.');
      }
      rethrow;
    }
  }

  /// 제약 1건 삭제(하드 삭제 — 잘못 등록한 항목 제거용).
  /// 이력을 남기려면 [setActive] 로 해제할 것.
  Future<void> delete(String id) async {
    await _client.from(_table).delete().eq('id', id);
  }
}
