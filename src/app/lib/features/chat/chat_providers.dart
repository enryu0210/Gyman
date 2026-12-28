/// 채팅 Riverpod providers (S2 / 2.3).
///
/// - [chatRepositoryProvider]
/// - [chatMessagesProvider] : (나, 상대) user_id 쌍별 실시간 메시지 스트림 (.family)
/// - [sendMessageControllerProvider] : 전송 액션 (`AsyncValue<void>`)
///
/// family 키는 Dart record `(String myUserId, String peerUserId)` — 값 동등성이
/// 있어 같은 대화는 캐시 공유, 다른 대화는 자동 분리된다.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';

import '../../core/supabase/supabase_client.dart';
import '../../domain/models/chat_message.dart';
import 'chat_repository.dart';

final chatRepositoryProvider = Provider<ChatRepository>((ref) {
  final client = ref.watch(supabaseClientProvider);
  return ChatRepository(client);
});

/// (나, 상대) 사이 메시지 실시간 스트림.
final chatMessagesProvider = StreamProvider.autoDispose
    .family<List<ChatMessage>, (String myUserId, String peerUserId)>(
        (ref, pair) {
  return ref.watch(chatRepositoryProvider).messagesWith(
        myUserId: pair.$1,
        peerUserId: pair.$2,
      );
});

/// 전송 컨트롤러. state = `AsyncValue<void>`.
///
/// 전송 성공 후 스트림이 새 메시지를 알아서 밀어주므로 별도 invalidate 불필요(실시간).
class SendMessageController extends AutoDisposeAsyncNotifier<void> {
  @override
  Future<void> build() async {}

  /// [content] 전송. 빈/공백은 무시(스낵바 없이 조용히). 실패는 state.hasError 로.
  Future<void> send({
    required String receiverId,
    required String content,
  }) async {
    final text = content.trim();
    if (text.isEmpty) return;
    state = const AsyncLoading();
    state = await AsyncValue.guard(() async {
      await ref.read(chatRepositoryProvider).send(
            receiverId: receiverId,
            content: text,
          );
    });
  }

  /// [file](선택한 사진)을 업로드 후 이미지 메시지로 전송. 실패는 state.hasError 로.
  /// 업로드+INSERT 보상 트랜잭션은 repository 가 담당.
  Future<void> sendImage({
    required String receiverId,
    required XFile file,
  }) async {
    state = const AsyncLoading();
    state = await AsyncValue.guard(() async {
      await ref.read(chatRepositoryProvider).sendImage(
            receiverId: receiverId,
            file: file,
          );
    });
  }
}

final sendMessageControllerProvider =
    AutoDisposeAsyncNotifierProvider<SendMessageController, void>(
  SendMessageController.new,
);

/// 같은 사진을 여러 대화에서 사용해도 각 메시지의 접근 이력이 남도록 캐시를 분리한다.
///
/// autoDispose 라 화면을 떠나면 캐시가 비워진다(서명 URL 은 만료가 있어 오래 들고 있을
/// 이유가 없음). 다시 열 때마다 현재 권한을 확인해 새 주소를 요청한다.
final chatImageUrlProvider =
    FutureProvider.autoDispose.family<String, (String, String)>((ref, key) {
  final (objectKey, messageId) = key;
  return ref.watch(chatRepositoryProvider).signedImageUrl(objectKey, messageId);
});
