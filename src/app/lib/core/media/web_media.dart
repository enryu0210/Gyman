import 'dart:async';

import 'package:image_picker/image_picker.dart';
import 'package:web/web.dart' as web;

void release(XFile file) {
  if (file.path.startsWith('blob:')) web.URL.revokeObjectURL(file.path);
}

Future<Duration> duration(XFile file) async {
  // 파일 선택기가 발급한 브라우저 내부 주소만 사용한다. 길이 확인 중 외부로 보내지 않는다.
  if (!file.path.startsWith('blob:')) throw FormatException();
  final video = web.HTMLVideoElement()..preload = 'metadata';
  final result = Completer<Duration>();
  final ready = video.onLoadedMetadata.listen((_) {
    if (result.isCompleted) return;
    final seconds = video.duration;
    if (!seconds.isFinite || seconds <= 0) {
      result.completeError(FormatException());
    } else {
      result.complete(Duration(microseconds: (seconds * 1000000).round()));
    }
  });
  final failed = video.onError.listen((_) {
    if (!result.isCompleted) result.completeError(FormatException());
  });
  try {
    video.src = file.path;
    return await result.future.timeout(const Duration(seconds: 20));
  } finally {
    await ready.cancel();
    await failed.cancel();
    video.removeAttribute('src');
    video.load();
  }
}
