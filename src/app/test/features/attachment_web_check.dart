import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:gyman/core/config/env.dart';
import 'package:gyman/core/media/attachment.dart';
import 'package:gyman/domain/models/class_video_mark.dart';
import 'package:gyman/features/chat/chat_repository.dart';
import 'package:gyman/features/trainer/member_card/class_video_repository.dart';
import 'package:gyman/features/videos/video_mark_repository.dart';
import 'package:image_picker/image_picker.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:web/web.dart' as web;

import 'center_media_web_check.dart';

// 가상 회원의 사진과 무음 단색 영상만 격리 서버에 보낸다.
Future<String> checkAttachments(
  SupabaseClient coach,
  SupabaseClient member,
  SupabaseClient other,
  String memberId,
) async {
  final trainer = coach.auth.currentUser!.id;
  final customer = member.auth.currentUser!.id;
  final bytes = base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
  );
  final photo = XFile.fromData(bytes, mimeType: 'image/png', name: '사진.png');
  try {
    await ChatRepository(coach).sendImage(receiverId: customer, file: photo);
  } finally {
    releaseSelection(photo);
  }
  final attachment = await member
      .from('messages')
      .select('id,image_path')
      .eq('sender_id', trainer)
      .not('image_path', 'is', null)
      .single();
  final key = attachment['image_path'] as String;
  expect(await member.storage.from('chat-images').download(key), bytes);
  if (Env.centerWeb) {
    await ChatRepository(coach).signedImageUrl(key, attachment['id'] as String);
    // 실제 경로라도 다른 메시지로 기록되면 안 된다.
    await expectLater(
      ChatRepository(
        coach,
      ).signedImageUrl(key, '00000000-0000-0000-0000-000000000000'),
      throwsA(isA<PostgrestException>()),
    );
    await checkExpiry(coach, key);
  }
  await expectLater(
    other.storage.from('chat-images').download(key),
    throwsA(isA<StorageException>()),
  );

  // 사용자가 선택을 취소하거나 손상된 영상을 고른 뒤에도 다음 선택이 정상 동작해야 한다.
  final canceled = XFile.fromData(bytes, mimeType: 'video/mp4');
  releaseSelection(canceled);
  final invalid = XFile.fromData(bytes, mimeType: 'video/mp4');
  try {
    await expectLater(inspectVideo(invalid), throwsFormatException);
  } finally {
    releaseSelection(invalid);
  }
  expect(await ClassVideoRepository(coach).listForMember(memberId), isEmpty);
  final clip = XFile.fromData(
    base64Decode(const String.fromEnvironment('BLUE_CLIP')),
    mimeType: 'video/mp4',
    name: '검증.mp4',
  );
  final videos = ClassVideoRepository(coach);
  try {
    final seconds = await inspectVideo(clip);
    expect(seconds, 2);
    await videos.upload(
      memberId: memberId,
      file: clip,
      uploadedBy: trainer,
      durationSec: seconds,
    );
  } finally {
    releaseSelection(clip);
  }
  final saved = (await videos.listForMember(memberId)).single;
  final link = await videos.signedVideoUrl(saved.storagePath);
  await expectLater(
    member.storage.from('class-videos').download(saved.storagePath),
    throwsA(isA<StorageException>()),
  );
  final player = web.HTMLVideoElement()..muted = true;
  try {
    final ready = player.onLoadedData.first;
    player.src = link;
    await ready.timeout(const Duration(seconds: 15));
    final sought = player.onSeeked.first;
    player.currentTime = 1.5;
    await sought.timeout(const Duration(seconds: 10));
    expect(player.currentTime, closeTo(1.5, 0.05));
    expect(player.videoWidth, 32);
  } finally {
    player.removeAttribute('src');
    player.load();
  }
  await VideoMarkRepository(coach).add(
    mark: ClassVideoMark(
      id: '',
      videoId: saved.id,
      tMs: 1500,
      bodyPart: 'knee',
      comment: '시간 확인',
      createdAt: DateTime.now(),
    ),
    createdBy: trainer,
  );
  expect(await VideoMarkRepository(member).listForVideo(saved.id), isEmpty);
  await expectLater(
    other.storage.from('class-videos').download(saved.storagePath),
    throwsA(isA<StorageException>()),
  );
  await videos.delete(id: saved.id, storagePath: saved.storagePath);
  return key;
}
