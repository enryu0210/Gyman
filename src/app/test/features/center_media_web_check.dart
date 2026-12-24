import 'dart:async';
import 'dart:js_interop';

import 'package:flutter_test/flutter_test.dart';
import 'package:gyman/core/media/private_link.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:web/web.dart' as web;

// 이미 열린 연결도 확인해야 재접속 때만 권한이 반영되는 실수를 발견할 수 있다.
class LiveChatCheck {
  final _received = <String>[];
  final _first = Completer<void>();

  static Future<LiveChatCheck> open(SupabaseClient client) async {
    final receiver = LiveChatCheck();
    final connected = Completer<void>();
    final channel = client.channel('center-media-check');
    addTearDown(() async => client.removeChannel(channel));
    channel
        // 소켓 연결 뒤에도 변경 구독을 준비하는 시간이 있어 서버 확인 뒤에만 보낸다.
        .onSystemEvents((payload) {
          if (connected.isCompleted || payload is! Map) return;
          if (payload['extension'] == 'postgres_changes' &&
              payload['status'] == 'ok') {
            connected.complete();
          }
        })
        .onPostgresChanges(
          event: PostgresChangeEvent.insert,
          schema: 'public',
          table: 'messages',
          callback: (change) {
            receiver._received.add(change.newRecord['receiver_id'] as String);
            if (!receiver._first.isCompleted) receiver._first.complete();
          },
        )
        .subscribe((status, error) {
          if (connected.isCompleted) return;
          if (error != null) {
            connected.completeError(StateError('격리 채팅 연결 실패'));
          }
        });
    await connected.future.timeout(
      const Duration(seconds: 15),
      onTimeout: () => throw StateError('격리 채팅 구독 준비 지연'),
    );
    return receiver;
  }

  Future<void> expectOnly(String user) async {
    await _first.future.timeout(
      const Duration(seconds: 15),
      onTimeout: () => throw StateError('격리 채팅 수신 지연'),
    );
    expect(_received, [user]);
  }
}

// 3분짜리 앱 링크와 별개로 짧은 시험 주소를 만들어 저장소의 실제 만료도 확인한다.
Future<void> checkExpiry(SupabaseClient coach, String path) async {
  expect(privateLinkSeconds, 180);
  final url = await coach.storage.from('chat-images').createSignedUrl(path, 2);
  Future<int> status() async {
    final response = await web.window
        .fetch(url.toJS, web.RequestInit(cache: 'no-store'))
        .toDart;
    return response.status;
  }

  expect(await status(), 200);
  await Future<void>.delayed(const Duration(seconds: 4));
  expect(await status(), anyOf(400, 401, 403, 404));
}
