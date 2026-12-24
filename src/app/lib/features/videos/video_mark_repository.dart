/// 수업 영상 시점 지적(`class_video_marks`) read/write — 역할 공용 (L2).
/// docs/design_movement_coaching.md §3.4
///
/// 회원은 원본과 마킹에 접근하지 않고 승인 전용 함수로만 조회한다.
///
/// 참고: src/supabase/migrations/0038_class_video_marks.sql
library;

import 'package:supabase_flutter/supabase_flutter.dart';

import '../../domain/models/class_video_mark.dart';

class VideoMarkRepository {
  final SupabaseClient _client;
  VideoMarkRepository(this._client);

  static const _table = 'class_video_marks';

  /// 조회 컬럼 — 테이블에 컬럼 추가 시 **이 문자열도 같이 갱신**할 것
  /// (빠뜨리면 그 필드만 조용히 null — CLAUDE.md).
  static const _columns =
      'id, video_id, t_ms, body_part, comment, created_by, created_at, class_video_publications(mark_id)';

  /// 영상 1개의 마킹 — 시점 오름차순.
  Future<List<ClassVideoMark>> listForVideo(String videoId) async {
    final rows = await _client
        .from(_table)
        .select(_columns)
        .eq('video_id', videoId)
        .order('t_ms', ascending: true);
    return (rows as List)
        .cast<Map<String, dynamic>>()
        .map(ClassVideoMark.fromRow)
        .toList(growable: false);
  }

  /// 마킹 1건 추가. created_by 는 호출(컨트롤러)이 현재 트레이너 user_id 로 주입.
  Future<String> add({
    required ClassVideoMark mark,
    required String createdBy,
  }) async {
    final payload = mark.toInsertPayload()..['created_by'] = createdBy;
    final row = await _client
        .from(_table)
        .insert(payload)
        .select('id')
        .single();
    return row['id'] as String;
  }

  /// 마킹 1건 삭제(하드 삭제 — 잘못 찍은 지점 제거).
  Future<void> delete(String id) async {
    await _client.from(_table).delete().eq('id', id).select('id').single();
  }

  Future<void> edit(ClassVideoMark mark) async {
    await _client
        .from(_table)
        .update({'comment': mark.comment.trim(), 'body_part': mark.bodyPart})
        .eq('id', mark.id)
        .eq('video_id', mark.videoId)
        .select('id')
        .single();
  }

  Future<void> approve(ClassVideoMark mark, String jpeg) async {
    // 서버가 미리보기와 현재 초안의 일치 여부를 잠금 안에서 확인한다.
    await _client.rpc(
      'approve_video_scene',
      params: {
        'p_mark': mark.id,
        'p_video': mark.videoId,
        'p_comment': mark.comment,
        'p_body_part': mark.bodyPart,
        'p_t_ms': mark.tMs,
        'p_frame': jpeg,
      },
    );
  }

  Future<void> withdraw(String id) async {
    await _client.rpc('withdraw_video_scene', params: {'p_mark': id});
  }
}
