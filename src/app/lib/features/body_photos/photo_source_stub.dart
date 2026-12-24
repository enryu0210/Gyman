import 'dart:typed_data';

// 사진 분석 시제품은 모델을 포함한 격리 웹에만 제공한다.
class PhotoSource {
  Future<String> read(Uint8List jpeg) =>
      Future.error(UnsupportedError('분석 모델이 준비되지 않았습니다.'));
  void cancel() {}
}
