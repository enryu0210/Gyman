import 'dart:typed_data';

// 모바일 앱에서는 기존 카메라와 사진 선택을 유지한다.
class LiveSource {
  Future<Uint8List> capture(
    Object host,
    String view,
    void Function(String, int) update,
    Uint8List? previous,
  ) => throw UnsupportedError('자동 촬영은 웹에서만 지원합니다.');
  void cancel() {}
}
