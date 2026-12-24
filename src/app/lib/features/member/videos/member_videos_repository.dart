import 'dart:convert';
import 'dart:typed_data';
import 'package:supabase_flutter/supabase_flutter.dart';

// 회원 앱에서는 원본 저장 경로나 재생 주소를 요청할 이유가 없다.
class ApprovedScene {
  final String id, feedback;
  final String? part;
  final int time;
  final DateTime date;
  final bool linked;
  final Uint8List photo;
  ApprovedScene.fromRow(Map<String, dynamic> row)
    : id = row['mark_id'] as String,
      feedback = row['comment'] as String,
      part = row['body_part'] as String?,
      time = (row['t_ms'] as num).toInt(),
      linked = row['lesson_at'] != null,
      date = DateTime.parse(
        (row['lesson_at'] ?? row['approved_at']) as String,
      ).toLocal(),
      photo = base64Decode(
        (row['jpeg'] as String).replaceAll(RegExp(r'\s'), ''),
      );
}

class MemberVideosRepository {
  final SupabaseClient _client;
  MemberVideosRepository(this._client);

  Future<List<ApprovedScene>> page(int offset) async {
    final rows = await _client.rpc(
      'my_video_scenes',
      params: {'p_offset': offset},
    );
    return (rows as List)
        .cast<Map<String, dynamic>>()
        .map(ApprovedScene.fromRow)
        .toList(growable: false);
  }
}
