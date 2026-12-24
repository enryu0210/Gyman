import 'dart:typed_data';

// 모바일 앱은 사진 선택기의 축소 JPEG만 허용한다.
Future<Uint8List> jpeg(Uint8List bytes) async {
  if (bytes.length < 3 ||
      bytes[0] != 255 ||
      bytes[1] != 216 ||
      bytes[2] != 255) {
    throw const FormatException('JPG 사진을 선택해 주세요.');
  }
  return bytes;
}
