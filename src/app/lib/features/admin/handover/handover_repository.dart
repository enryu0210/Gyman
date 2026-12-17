import 'package:supabase_flutter/supabase_flutter.dart';

typedef Json = Map<String, dynamic>;

String _displayName(Json row) {
  final name = row['name'] as String;
  final suffix = row['suffix'] as String?;
  // 동명이인은 구분하되 신청 화면에 전화번호 전체를 노출하지 않는다.
  return suffix == null || suffix.isEmpty ? name : '$name · $suffix';
}

class HandoverTrainer {
  final String id;
  final String name;
  HandoverTrainer.fromJson(Json row)
    : id = row['id'] as String,
      name = _displayName(row);
}

class HandoverMember {
  final String id;
  final String name;
  final String trainerId;
  final String trainer;
  final int contracts;
  final int remaining;
  final int bookings;
  final bool linked;
  final bool mixed;
  final String revision;

  HandoverMember.fromJson(Json row)
    : id = row['id'] as String,
      name = _displayName(row),
      trainerId = row['trainer_id'] as String,
      trainer = row['trainer'] as String,
      contracts = row['contracts'] as int,
      remaining = row['remaining'] as int,
      bookings = row['bookings'] as int,
      linked = row['linked'] as bool,
      mixed = row['mixed'] as bool,
      revision = row['revision'] as String;

  String get summary => contracts == 0
      ? '계약 없음'
      : '계약 $contracts건 · 잔여 $remaining회 · 예약 $bookings건';
}

class HandoverHistory {
  final String member;
  final String previous;
  final String next;
  final String actor;
  final DateTime date;
  final int contracts;
  final int remaining;
  final int bookings;

  HandoverHistory.fromJson(Json row)
    : member = row['name'] as String,
      previous = row['previous'] as String,
      next = row['next'] as String,
      actor = row['actor'] as String,
      date = DateTime.parse(row['created_at'] as String).toLocal(),
      contracts = row['contracts'] as int,
      remaining = row['remaining'] as int,
      bookings = row['bookings'] as int;
}

class HandoverOverview {
  final List<HandoverTrainer> trainers;
  final List<HandoverMember> members;
  final List<HandoverHistory> history;

  HandoverOverview.fromJson(Json data)
    : trainers = (data['trainers'] as List)
          .cast<Json>()
          .map(HandoverTrainer.fromJson)
          .toList(),
      members = (data['members'] as List)
          .cast<Json>()
          .map(HandoverMember.fromJson)
          .toList(),
      history = (data['history'] as List)
          .cast<Json>()
          .map(HandoverHistory.fromJson)
          .toList();
}

class HandoverFailure implements Exception {
  const HandoverFailure(this.message);
  final String message;
}

class HandoverRepository {
  HandoverRepository(this._client, this._account);
  final SupabaseClient _client;
  final String? _account;

  void _checkAccount() {
    if (_account == null || _client.auth.currentUser?.id != _account) {
      throw const HandoverFailure('로그인 계정이 변경되었습니다. 목록을 다시 열어 주세요.');
    }
  }

  Future<HandoverOverview> load() async {
    _checkAccount();
    final data = await _client.rpc('admin_handover_overview');
    _checkAccount();
    return HandoverOverview.fromJson(data as Json);
  }

  Future<void> transfer(HandoverMember member, String nextId) async {
    _checkAccount();
    try {
      // 확인 시점과 계약·수업이 달라졌으면 DB가 전체를 거절한다.
      await _client.rpc(
        'handover_member',
        params: {
          'p_member_id': member.id,
          'p_previous_id': member.trainerId,
          'p_next_id': nextId,
          'p_revision': member.revision,
        },
      );
    } on PostgrestException catch (error) {
      if (const {'PT400', 'PT403', 'PT409', 'PT422'}.contains(error.code)) {
        throw HandoverFailure(error.message);
      }
      rethrow;
    }
  }
}
