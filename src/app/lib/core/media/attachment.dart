import 'dart:typed_data';

import 'package:image_picker/image_picker.dart';

import 'local_media.dart'
    if (dart.library.js_interop) 'web_media.dart'
    as media;

const maxVideoSeconds = 120;
const maxVideoBytes = 250 * 1024 * 1024;
const maxChatBytes = 5 * 1024 * 1024;

class AttachmentError implements Exception {
  const AttachmentError(this.message);
  final String message;
}

// 서버 예외에 담긴 저장소 경로나 임시 주소를 화면에 노출하지 않는다.
String attachmentError(Object? error, String fallback) =>
    error is AttachmentError ? error.message : fallback;

void releaseSelection(XFile file) => media.release(file);

Future<int> checkVideoSize(XFile file) async {
  final size = await file.length();
  if (size <= 0 || size > maxVideoBytes) {
    throw const AttachmentError('빈 파일이거나 영상 용량이 250MB를 넘습니다.');
  }
  return size;
}

int checkedSeconds(Duration duration) {
  // 120.1초가 반올림으로 허용되지 않게 원래 길이로 먼저 비교한다.
  if (duration <= Duration.zero ||
      duration > const Duration(seconds: maxVideoSeconds)) {
    throw const AttachmentError('길이가 0초보다 길고 120초 이하인 영상을 선택해 주세요.');
  }
  return (duration.inMicroseconds / Duration.microsecondsPerSecond).ceil();
}

Future<int> inspectVideo(XFile file) async {
  await checkVideoSize(file);
  return checkedSeconds(await media.duration(file));
}

bool _matches(Uint8List bytes, int start, List<int> signature) {
  if (bytes.length < start + signature.length) return false;
  for (var i = 0; i < signature.length; i++) {
    if (bytes[start + i] != signature[i]) return false;
  }
  return true;
}

Future<Uint8List> readVideo(XFile file, int size, int? seconds) async {
  if (seconds == null) throw const AttachmentError('영상 길이를 확인해 주세요.');
  checkedSeconds(Duration(seconds: seconds));
  // 동의 전에 영상 전체를 메모리에 복사하지 않는다.
  final bytes = await file.readAsBytes();
  if (bytes.length != size ||
      size > maxVideoBytes ||
      !_matches(bytes, 4, 'ftyp'.codeUnits) ||
      bytes.length < 12 ||
      _matches(bytes, 8, 'qt  '.codeUnits) ||
      (file.mimeType?.isNotEmpty == true &&
          file.mimeType != 'video/mp4' &&
          file.mimeType != 'application/octet-stream')) {
    throw const AttachmentError('MP4 형식의 영상만 올릴 수 있습니다.');
  }
  return bytes;
}

Future<({String format, Uint8List bytes})> readChatImage(XFile file) async {
  final size = await file.length();
  if (size <= 0 || size > maxChatBytes) {
    throw const AttachmentError('빈 파일이거나 사진 용량이 5MB를 넘습니다.');
  }
  final bytes = await file.readAsBytes();
  if (bytes.length != size) throw const AttachmentError('사진을 다시 선택해 주세요.');
  if (_matches(bytes, 0, [255, 216, 255])) {
    return (format: 'jpeg', bytes: bytes);
  }
  if (_matches(bytes, 0, [137, 80, 78, 71, 13, 10, 26, 10])) {
    return (format: 'png', bytes: bytes);
  }
  if (_matches(bytes, 0, 'RIFF'.codeUnits) &&
      _matches(bytes, 8, 'WEBP'.codeUnits)) {
    return (format: 'webp', bytes: bytes);
  }
  throw const AttachmentError('JPG, PNG, WebP 사진만 보낼 수 있습니다.');
}
