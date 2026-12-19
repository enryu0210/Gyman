/// 문의가 접수된 센터를 기준으로 목록·건수·처리를 함께 제한한다.
/// 서버가 접수 시 소속을 기록하며, 최종 권한은 0046의 행 보안 정책이 검사한다.
library;

import 'package:supabase_flutter/supabase_flutter.dart';

typedef SupportScope = ({
  String userId,
  String? centerId,
  bool isServiceOperator,
});

/// 문의 1건.
class SupportInquiry {
  final String id;
  final String? userId;
  final String? centerId;
  final String? role;
  final String message;
  final String? appVersion;

  /// 'open'(미처리) | 'handled'(처리완료).
  final String status;
  final DateTime? createdAt;
  final DateTime? handledAt;

  const SupportInquiry({
    required this.id,
    required this.userId,
    this.centerId,
    required this.role,
    required this.message,
    required this.appVersion,
    required this.status,
    required this.createdAt,
    required this.handledAt,
  });

  bool get isOpen => status == 'open';

  static SupportInquiry _fromRow(Map<String, dynamic> r) => SupportInquiry(
    id: r['id'] as String,
    userId: r['user_id'] as String?,
    centerId: r['center_id'] as String?,
    role: r['role'] as String?,
    message: (r['message'] as String?) ?? '',
    appVersion: r['app_version'] as String?,
    status: (r['status'] as String?) ?? 'open',
    createdAt: _parseDate(r['created_at']),
    handledAt: _parseDate(r['handled_at']),
  );

  static DateTime? _parseDate(dynamic v) {
    if (v == null) return null;
    return DateTime.tryParse(v.toString())?.toLocal();
  }
}

class SupportInboxRepository {
  final SupabaseClient _client;
  final SupportScope _scope;

  SupportInboxRepository(this._client, this._scope);

  PostgrestFilterBuilder<T> _scoped<T>(PostgrestFilterBuilder<T> query) {
    // 인증 이벤트가 화면에 도착하기 전에 다른 계정으로 바뀌어도 이전 요청을 보내지 않는다.
    if (_client.auth.currentUser?.id != _scope.userId) {
      throw StateError('로그인 계정이 변경되었습니다.');
    }
    if (_scope.isServiceOperator) return query;
    final centerId = _scope.centerId;
    if (centerId == null) throw StateError('관리 센터가 지정되지 않았습니다.');
    return query.eq('center_id', centerId);
  }

  static const _columns =
      'id, center_id, role, message, app_version, status, created_at, handled_at';

  /// 미처리 건수를 서버에서 세어 목록 조회의 행 수 제한에 영향을 받지 않는다.
  Future<int> countOpen() async => await _scoped(
    _client.from('support_inquiries').count().eq('status', 'open'),
  );

  Future<List<SupportInquiry>> fetchAll({bool unassignedOnly = false}) async {
    var query = _scoped(_client.from('support_inquiries').select(_columns));
    if (unassignedOnly) {
      if (!_scope.isServiceOperator) throw StateError('운영자만 미배정 문의를 볼 수 있습니다.');
      query = query.isFilter('center_id', null);
    }
    final rows = await query
        // 미처리(open)가 위로, 그 안에서 최신순.
        .order('status', ascending: false)
        .order('created_at', ascending: false);
    return (rows as List)
        .map((e) => SupportInquiry._fromRow(e as Map<String, dynamic>))
        .toList();
  }

  /// 문의를 처리완료로 표시.
  Future<void> markHandled(String id) async {
    // 권한 변경·중복 처리로 0건이 수정되면 성공으로 표시하지 않는다. 처리 시각은 서버가 기록한다.
    await _scoped(
      _client.from('support_inquiries').update({'status': 'handled'}),
    ).eq('id', id).eq('status', 'open').select('id').single();
  }
}
