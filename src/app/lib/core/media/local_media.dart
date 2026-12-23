import 'dart:io';

import 'package:image_picker/image_picker.dart';
import 'package:video_player/video_player.dart';

// 기기에서 사용자가 선택한 원본 파일은 앱이 삭제하지 않는다.
void release(XFile file) {}

Future<Duration> duration(XFile file) async {
  final player = VideoPlayerController.file(File(file.path));
  try {
    await player.initialize().timeout(const Duration(seconds: 20));
    return player.value.duration;
  } finally {
    await player.dispose();
  }
}
