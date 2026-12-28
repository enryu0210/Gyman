import 'package:supabase_flutter/supabase_flutter.dart';

import '../config/env.dart';

// 이미 발급한 주소는 인계 시 회수할 수 없어 센터 웹에서는 2분 영상에 여유 1분만 둔다.
// 이 값은 앱에서 발급한 링크에만 적용된다. 저장소의 읽기 권한은 별도로 검사한다.
const privateLinkSeconds = Env.centerWeb ? 180 : 3600;

Future<String> privateMediaLink(
  SupabaseClient client,
  String bucket,
  String path, {
  String? messageId,
}) async {
  final link = await client.storage
      .from(bucket)
      .createSignedUrl(path, privateLinkSeconds);
  if (Env.centerWeb) {
    // 권한이 바뀌었거나 기록에 실패하면 재생기에 링크를 전달하지 않는다.
    await client.rpc(
      'record_center_media',
      params: {'p_bucket': bucket, 'p_path': path, 'p_message_id': ?messageId},
    );
  }
  return link;
}
