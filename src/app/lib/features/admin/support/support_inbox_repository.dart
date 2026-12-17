/// 접수 당시 센터가 기준이므로 현재 회원 명단으로 문의 범위를 다시 계산하지 않는다.
/// 서버가 센터 관리자와 서비스 운영자의 열람 및 처리 권한을 구분한다(0046).
library;

import 'package:supabase_flutter/supabase_flutter.dart';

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

  SupportInboxRepository(this._client);

  static const _columns =
      'id, user_id, center_id, role, message, app_version, status, created_at, handled_at';

  /// 권한 내 미처리 문의가 먼저 오도록 open을 handled보다 앞에 둔다.
  Future<List<SupportInquiry>> fetchAll() async {
    final rows = await _client
        .from('support_inquiries')
        .select(_columns)
        // 미처리(open)가 위로, 그 안에서 최신순.
        .order('status', ascending: false)
        .order('created_at', ascending: false);
    return (rows as List)
        .map((e) => SupportInquiry._fromRow(e as Map<String, dynamic>))
        .toList();
  }

  /// 문의를 처리완료로 표시.
  Future<void> markHandled(String id) async {
    // 처리 권한이 사라졌거나 다른 기기에서 먼저 처리한 경우 성공으로 표시하지 않는다.
    await _client
        .from('support_inquiries')
        .update({'status': 'handled'})
        .eq('id', id)
        .eq('status', 'open')
        .select('id')
        .single();
  }
}
