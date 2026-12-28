import 'dart:typed_data';
import 'dart:ui' as ui;

// 웹 실시간 영상과 직접 고른 사진을 같은 해상도에서 비교해 기기 화소 차이를 줄인다.
const qualitySize = 256;

String photoQuality(Uint8List rgba, int width, int height) {
  if (width < 12 || height < 12 || rgba.length != width * height * 4) {
    return 'unknown';
  }
  final gray = Uint8List(width * height);
  var light = 0;
  var pixels = 0;
  var edges = 0;
  var detail = 0;
  final steps = [1, width];
  // 양옆 배경 대신 사람이 서는 중앙 영역에서 밝기와 윤곽의 급격한 변화를 측정한다.
  for (var y = 0; y < height; y++) {
    for (var x = width ~/ 5; x < width * 4 ~/ 5; x++) {
      final i = y * width + x;
      final p = i * 4;
      final value = (77 * rgba[p] + 150 * rgba[p + 1] + 29 * rgba[p + 2]) >> 8;
      gray[i] = value;
      if (y < 2 || x < width ~/ 5 + 2) continue;
      pixels++;
      light += value;
      for (final step in steps) {
        final delta = value - gray[i - step];
        final prior = gray[i - step] - gray[i - 2 * step];
        edges += delta.abs();
        detail += (delta - prior).abs();
      }
    }
  }
  if (light < pixels * 48) return 'dark';
  if (light > pixels * 238) return 'bright';
  // 대비가 낮은 사진을 무조건 흐림으로 단정하지 않고 초점 재확인을 권한다.
  if (edges < pixels || detail < edges * 0.85) return 'blur';
  return 'ok';
}

String? qualityAdvice(String status) => switch (status) {
  'dark' => '화면이 어두워요. 몸 앞쪽에 조명을 더해 주세요.',
  'bright' => '화면이 너무 밝아요. 강한 빛을 피해 주세요.',
  'blur' => '윤곽이 흐려요. 카메라를 고정하고 초점을 맞춰 주세요.',
  'unknown' => '화질을 확인하지 못했어요. 밝기와 초점을 직접 확인해 주세요.',
  _ => null,
};

Future<String?> inspectJpeg(Uint8List bytes) async {
  try {
    final codec = await ui.instantiateImageCodec(
      bytes,
      targetWidth: qualitySize,
      targetHeight: qualitySize,
    );
    try {
      final image = (await codec.getNextFrame()).image;
      try {
        final data = await image.toByteData();
        if (data == null) return qualityAdvice('unknown');
        return qualityAdvice(
          photoQuality(
            data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
            image.width,
            image.height,
          ),
        );
      } finally {
        image.dispose();
      }
    } finally {
      codec.dispose();
    }
  } catch (_) {
    // 화질 보조 기능이 지원되지 않아도 기존 수동 저장 절차를 유지한다.
    return qualityAdvice('unknown');
  }
}
