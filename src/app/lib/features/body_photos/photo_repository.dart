import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/config/env.dart';
import '../../core/supabase/supabase_client.dart';
import '../../domain/models/body_assessment.dart';

final photoRepository = Provider(
  (ref) => PhotoRepository(ref.watch(supabaseClientProvider)),
);
final photoAlbum = FutureProvider.autoDispose.family<PhotoAlbum?, String?>(
  (ref, id) => ref.watch(photoRepository).album(id),
);

// 주소를 만들어 캐시하지 않는다. 화면에서 선택한 두 장만 인증된 요청으로 읽는다.
final photoBytes = FutureProvider.autoDispose.family<Uint8List, String>(
  (ref, path) => ref.watch(photoRepository).read(path),
);

class PhotoAlbum {
  final String memberId;
  final bool consent, canAdd, canAnalyze;
  final String? revision;
  final List<BodyAssessment> rows;
  const PhotoAlbum(
    this.memberId,
    this.consent,
    this.canAdd,
    this.canAnalyze,
    this.revision,
    this.rows,
  );
}

class PhotoRepository {
  PhotoRepository(this._client);
  final SupabaseClient _client;
  static const _bucket = 'body-photos';
  static const _table = 'body_assessments';

  Future<PhotoAlbum?> album(String? memberId) async {
    final profile = await _client
        .from('member_profiles')
        .select(
          'id,body_photo_consent,photo_consent_changed_at,ai_consent_effective',
        )
        .eq(
          memberId == null ? 'user_id' : 'id',
          memberId ?? _client.auth.currentUser!.id,
        )
        .maybeSingle();
    if (profile == null) return null;
    final id = profile['id'] as String;
    final revision = profile['photo_consent_changed_at'] as String?;
    final agreed = profile['body_photo_consent'] == true && revision != null;
    final allowed = memberId != null && agreed && await canAdd(id);
    // 회원 화면에는 승인된 설명과 사진만 필요하다. 분석 원본은 어느 쪽도 요청하지 않는다.
    final rows = await _client
        .from(_table)
        .select('id,member_id,photos,trainer_comment,assessed_at')
        .eq('member_id', id)
        .order('assessed_at', ascending: false)
        .order('id', ascending: false);
    return PhotoAlbum(
      id,
      agreed,
      allowed,
      allowed && profile['ai_consent_effective'] == true,
      revision,
      rows
          .map(BodyAssessment.fromRow)
          .where((row) => memberId != null || row.isVisibleToMember)
          .toList(),
    );
  }

  Future<bool> canAdd(String id) async =>
      await _client.rpc('can_add_body_photo', params: {'p_member': id}) == true;

  // 열린 화면에서 다시 촬영해도 인계 전 권한이나 철회 전 동의를 재사용하지 않는다.
  Future<bool> mayGuide(PhotoAlbum album) async {
    if (!album.canAnalyze || !await canAdd(album.memberId)) return false;
    final profile = await _client
        .from('member_profiles')
        .select('photo_consent_changed_at,ai_consent_effective')
        .eq('id', album.memberId)
        .maybeSingle();
    return profile != null &&
        profile['ai_consent_effective'] == true &&
        profile['photo_consent_changed_at'] == album.revision;
  }

  Future<bool> mayAnalyze(PhotoAlbum album, String recordId) async {
    if (!await mayGuide(album)) return false;
    return await _client
            .from(_table)
            .select('id')
            .eq('member_id', album.memberId)
            .eq('id', recordId)
            .maybeSingle() !=
        null;
  }

  Future<void> consent(PhotoAlbum album) async {
    await _client.rpc(
      'set_my_photo_consent',
      params: {
        'p_member': album.memberId,
        'p_agree': !album.consent,
        'p_previous': album.revision,
      },
    );
  }

  Future<Uint8List> read(String path) async {
    if (Env.centerWeb) {
      await _client.rpc(
        'record_center_media',
        params: {'p_bucket': _bucket, 'p_path': path},
      );
    }
    return _client.storage.from(_bucket).download(path);
  }

  // 업로드와 기록이 같은 UUID를 써야 다른 회차 사진이 실수로 공개되지 않는다.
  String _id() {
    final random = Random.secure();
    return 'xxxxxxxx-xxxx-4xxx-yxxx-xxxxxxxxxxxx'.replaceAllMapped(
      RegExp('[xy]'),
      (m) => (m[0] == 'y' ? 8 + random.nextInt(4) : random.nextInt(16))
          .toRadixString(16),
    );
  }

  Future<String> save(
    String memberId,
    BodyPhotoView view,
    DateTime day,
    Uint8List bytes,
  ) async {
    final id = _id();
    final path = BodyAssessment.photoPath(
      memberId: memberId,
      assessmentId: id,
      view: view,
    );
    final files = _client.storage.from(_bucket);
    final actor = _client.auth.currentUser!.id;
    await files.uploadBinary(
      path,
      bytes,
      fileOptions: const FileOptions(
        contentType: 'image/jpeg',
        cacheControl: '0',
      ),
    );
    try {
      await _client.from(_table).insert({
        'id': id,
        'member_id': memberId,
        'photos': {view.code: path},
        'recorded_by': actor,
        // 당일 여러 번 촬영하면 마지막 사진을 기본으로 쓴다. 옛 사진은 한국 정오로 기록한다.
        'assessed_at': _captureTime(day).toIso8601String(),
      });
    } on PostgrestException {
      // DB가 명확히 거절했을 때만 보상 삭제한다. 응답만 유실된 성공 건은 보존한다.
      await files.remove([path]);
      rethrow;
    }
    return id;
  }

  Future<void> review(BodyAssessment row, String? comment) async {
    final update = _client
        .from(_table)
        .update({'trainer_comment': comment})
        .eq('id', row.id)
        .eq('member_id', row.memberId);
    // 다른 창에서 이미 철회하거나 검수한 설명을 오래된 창이 덮지 않도록 한다.
    final checked = row.trainerComment == null
        ? update.isFilter('trainer_comment', null)
        : update.eq('trainer_comment', row.trainerComment!);
    await checked.select('id').single();
  }

  DateTime _captureTime(DateTime day) {
    final now = DateTime.now().toUtc();
    final korea = now.add(const Duration(hours: 9));
    if (day.year == korea.year &&
        day.month == korea.month &&
        day.day == korea.day) {
      return now;
    }
    return DateTime.utc(day.year, day.month, day.day, 3);
  }
}
