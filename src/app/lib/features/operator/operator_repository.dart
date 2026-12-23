import 'package:supabase_flutter/supabase_flutter.dart';

import 'center_invitation.dart';

/// 미등록 상태를 무료 체험이나 결제 완료로 추정하지 않는다.
enum Subscription {
  trial('체험 중'),
  active('이용 중'),
  paused('일시 정지'),
  ended('종료');

  const Subscription(this.label);
  final String label;
}

enum Payment {
  unbilled('청구 전'),
  pending('수납 대기'),
  paid('수납 완료'),
  overdue('연체');

  const Payment(this.label);
  final String label;
}

class ServiceCenter {
  final String id;
  final String name;
  final int? revision;
  final Subscription? subscription;
  final Payment? payment;
  final DateTime? recordedAt;

  ServiceCenter.fromJson(Map<String, dynamic> row)
    : id = row['id'] as String,
      name = row['name'] as String,
      revision = (row['revision'] as num?)?.toInt(),
      subscription = row['subscription'] == null
          ? null
          : Subscription.values.byName(row['subscription'] as String),
      payment = row['payment'] == null
          ? null
          : Payment.values.byName(row['payment'] as String),
      recordedAt = row['recorded_at'] == null
          ? null
          : DateTime.parse(row['recorded_at'] as String).toLocal();
}

class ServiceIncident {
  final String id;
  final String title;
  final DateTime openedAt;
  final DateTime? resolvedAt;

  ServiceIncident.fromJson(Map<String, dynamic> row)
    : id = row['id'] as String,
      title = row['title'] as String,
      openedAt = DateTime.parse(row['opened_at'] as String).toLocal(),
      resolvedAt = row['resolved_at'] == null
          ? null
          : DateTime.parse(row['resolved_at'] as String).toLocal();
}

class OperatorOverview {
  final List<ServiceCenter> centers;
  final List<ServiceIncident> incidents;
  final int unassigned;

  OperatorOverview.fromJson(Map<String, dynamic> row)
    : centers = [
        for (final c in row['centers'] as List) ServiceCenter.fromJson(c),
      ],
      incidents = [
        for (final i in row['incidents'] as List) ServiceIncident.fromJson(i),
      ],
      unassigned = (row['unassigned'] as num).toInt();
}

class OperatorRepository implements InvitationRepository {
  OperatorRepository(this._client, this._userId);
  final SupabaseClient _client;
  final String _userId;

  // 작업 중 다른 운영자로 전환되더라도 이전 화면의 입력을 새 계정으로 저장하지 않는다.
  Future<dynamic> _call(String name, [Map<String, dynamic>? params]) async {
    if (_client.auth.currentUser?.id != _userId) {
      throw StateError('로그인 계정이 변경되었습니다.');
    }
    return _client.rpc(name, params: params);
  }

  Future<Map<String, dynamic>> retentionHealth() async =>
      (await _call('ai_retention_health') as Map).cast<String, dynamic>();

  Future<OperatorOverview> overview() async =>
      OperatorOverview.fromJson(await _call('operator_overview'));

  // 새 센터의 이름을 재검색하지 않고 DB가 반환한 ID로 초대 대상을 고정한다.
  Future<String> addCenter(String name) async =>
      await _call('operator_add_center', {'p_name': name.trim()}) as String;

  @override
  Future<CenterInvitations> invites(String centerId) async =>
      CenterInvitations.fromJson(
        await _call('operator_admin_invites', {'p_center_id': centerId}),
      );

  @override
  Future<IssuedInvite> issueInvite(
    String centerId,
    String name,
    String email, {
    String? replaceId,
  }) async {
    final row = await _call('operator_issue_admin_invite', {
      'p_center_id': centerId,
      'p_name': name.trim(),
      'p_email': email.trim().toLowerCase(),
      'p_replace_id': ?replaceId,
    });
    return IssuedInvite(
      code: row['code'] as String,
      expiresAt: DateTime.parse(row['expires_at'] as String).toLocal(),
    );
  }

  @override
  Future<void> cancelInvite(String id) async {
    await _call('operator_cancel_admin_invite', {'p_id': id});
  }

  Future<void> recordSubscription(
    ServiceCenter center,
    Subscription subscription,
    Payment payment,
  ) async {
    // 이전 버전을 함께 보내 다른 운영자가 먼저 저장한 기록을 보호한다.
    await _call('operator_record_subscription', {
      'p_center_id': center.id,
      'p_revision': center.revision,
      'p_subscription': subscription.name,
      'p_payment': payment.name,
    });
  }

  Future<void> reportIncident(String title) async {
    await _call('operator_report_incident', {'p_title': title.trim()});
  }

  Future<void> resolveIncident(String id) async {
    await _call('operator_resolve_incident', {'p_id': id});
  }
}
