import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:gyman/core/media/attachment.dart';
import 'package:image_picker/image_picker.dart';
import 'package:mocktail/mocktail.dart';

// 250MB를 실제로 할당하지 않고, 읽기 전에 용량으로 차단하는 순서까지 검사한다.
class _LargeFile extends Mock implements XFile {}

void main() {
  test('확장자가 잘못되어도 사진 형식은 바이트로 구분한다', () async {
    for (final pair in {
      'jpeg': [255, 216, 255, 217],
      'png': [137, 80, 78, 71, 13, 10, 26, 10],
      'webp': 'RIFF0000WEBP'.codeUnits,
    }.entries) {
      final file = XFile.fromData(
        Uint8List.fromList(pair.value),
        name: '사진.jpg',
      );
      expect((await readChatImage(file)).format, pair.key);
      releaseSelection(file);
    }
  });
  test('잘못된 사진, 빈 파일과 용량 초과를 거부한다', () async {
    for (final size in [0, 8, maxChatBytes + 1]) {
      final file = XFile.fromData(Uint8List(size), name: 'file.png');
      await expectLater(readChatImage(file), throwsA(isA<AttachmentError>()));
      releaseSelection(file);
    }
  });
  test('영상 길이 상한과 측정 실패를 확인한다', () {
    expect(checkedSeconds(const Duration(seconds: 120)), 120);
    expect(checkedSeconds(const Duration(milliseconds: 100)), 1);
    for (final ms in [0, 120001]) {
      expect(
        () => checkedSeconds(Duration(milliseconds: ms)),
        throwsA(isA<AttachmentError>()),
      );
    }
  });
  test('250MB 경계는 허용하고 1바이트라도 더 크면 영상 로드를 막는다', () async {
    final file = _LargeFile();
    when(file.length).thenAnswer((_) async => maxVideoBytes);
    expect(await checkVideoSize(file), maxVideoBytes);
    when(file.length).thenAnswer((_) async => maxVideoBytes + 1);
    await expectLater(inspectVideo(file), throwsA(isA<AttachmentError>()));
    verifyNever(file.readAsBytes);
    verifyNever(() => file.path);
  });
  test('확장자만 MP4인 파일과 길이가 없는 파일을 거절한다', () async {
    final file = XFile.fromData(Uint8List(32), name: 'test.mp4');
    for (final seconds in [null, 1, 121]) {
      await expectLater(
        readVideo(file, 32, seconds),
        throwsA(isA<AttachmentError>()),
      );
    }
    releaseSelection(file);
  });
}
