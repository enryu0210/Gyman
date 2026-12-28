import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:gyman/domain/photo_quality.dart';

// 합성 무늬로 조명과 윤곽 변화만 분리한다. 회원 사진은 시험에 쓰지 않는다.
String measure(int Function(int x) value) {
  const size = qualitySize;
  final data = Uint8List(size * size * 4);
  for (var i = 0; i < size * size; i++) {
    data.fillRange(i * 4, i * 4 + 3, value(i % size));
    data[i * 4 + 3] = 255;
  }
  return photoQuality(data, size, size);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('사진을 디코딩하고 손상된 파일은 수동 확인으로 안내한다', () async {
    // 직접 고른 사진과 같은 디코더를 통과하는 한 픽셀짜리 검은 시험 이미지다.
    final black = base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
    );
    expect(await inspectJpeg(black), qualityAdvice('dark'));
    expect(await inspectJpeg(Uint8List(0)), qualityAdvice('unknown'));
  });
  test('조명 부족과 과노출을 구분한다', () {
    expect(measure((x) => 20), 'dark');
    expect(measure((x) => 250), 'bright');
  });
  test('윤곽이 약한 화면과 뚜렷한 화면을 구분한다', () {
    expect(measure((x) => x), 'blur');
    expect(measure((x) => 120), 'blur');
    expect(measure((x) => x % 20 < 10 ? 60 : 200), 'ok');
  });
  test('잘못된 입력은 화질 통과로 처리하지 않는다', () {
    expect(photoQuality(Uint8List(3), 300, 300), 'unknown');
    expect(qualityAdvice('unknown'), isNotNull);
    expect(qualityAdvice('ok'), isNull);
  });
}
