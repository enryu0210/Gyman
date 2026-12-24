// 격리된 브라우저의 추정 결과가 나온 뒤에만 정답과 합친다. 앱과 동일한 파서·거리·각도 계산을 사용한다.
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import '../../src/app/lib/domain/front_photo_pose.dart';
import '../../src/app/lib/domain/photo_joints.dart';
import '../../src/app/lib/domain/posture_metrics.dart';

typedef Row = Map<String, dynamic>;

List<Row> readRows(String file) =>
    (jsonDecode(File(file).readAsStringSync()) as List).cast<Row>();

const coco = {
  PoseLandmarkType.leftShoulder: 5,
  PoseLandmarkType.rightShoulder: 6,
  PoseLandmarkType.leftHip: 11,
  PoseLandmarkType.rightHip: 12,
};

String stats(Iterable<double> values) {
  final sorted = values.toList()..sort();
  if (sorted.isEmpty) return '측정 없음';
  final n = sorted.length;
  final mean = sorted.reduce((a, b) => a + b) / n;
  final median = (sorted[n ~/ 2] + sorted[(n - 1) ~/ 2]) / 2;
  final p90 = sorted[(n * 0.9).ceil() - 1];
  return [mean, median, p90].map((v) => v.toStringAsFixed(2)).join(' / ');
}

void summarize(List<Row> results, Map<int, Row> truth, String mode) {
  final cases = results.where((row) => row['mode'] == mode).toList();
  if (cases.length != truth.length ||
      cases.map((r) => r['id']).toSet().length != truth.length) {
    throw StateError('검증 자료가 누락되었거나 중복됐습니다.');
  }
  final errors = <JointDifference>[];
  final relative = <double>[];
  var frontal = 0, unexpected = 0;
  final ids = <int>[];
  for (final row in cases) {
    final item = truth[row['id']]!;
    final points = item['keypoints'] as List;
    // 사진의 방향을 임의로 뒤집지 않는다. 좌우 순서는 정면 여부를 가늠하는 보조 지표다.
    final ordered =
        points[5][0] > points[6][0] && points[11][0] > points[12][0];
    if (ordered) frontal++;
    final model = frontPhotoPose(jsonEncode(row['output']));
    if (model == null) continue;
    if (!ordered) unexpected++;
    final rect = row['rect'] as List;
    if (model.imageWidth != rect[2] - rect[0] ||
        model.imageHeight != rect[3] - rect[1]) {
      throw StateError('촬영 영역의 크기가 다릅니다.');
    }
    final reference = PoseSnapshot(
      imageWidth: model.imageWidth,
      imageHeight: model.imageHeight,
      points: {
        for (final entry in coco.entries)
          entry.key: PoseKeypoint(
            x: (points[entry.value][0] - rect[0]) / model.imageWidth,
            y: (points[entry.value][1] - rect[1]) / model.imageHeight,
          ),
      },
    );
    final delta = JointDifference(model, reference);
    errors.add(delta);
    ids.add(item['id'] as int);
    final box = item['box'] as List;
    final span = math.max(box[2] as num, box[3] as num);
    relative.addAll(jointOrder.map((key) => delta.pixels(key) * 100 / span));
  }
  final count = relative.where((v) => v <= 5).length;
  print(
    '\n$mode · 표시 ${errors.length}/${cases.length} · 정면 순서 $frontal장 중 ${errors.length - unexpected}장 표시 · 순서 불일치 표시 $unexpected장',
  );
  print('표시 사진 번호 ${ids.join(", ")}');
  print('평균 / 중앙값 / 90백분위수');
  print('전체 위치(px) ${stats(errors.expand((e) => jointOrder.map(e.pixels)))}');
  for (final key in jointOrder) {
    print('${key.title}(px) ${stats(errors.map((e) => e.pixels(key)))}');
  }
  print('인물 상자 긴 변 대비(%) ${stats(relative)} · 5% 이내 $count/${relative.length}');
  for (final key in PostureMetricKey.values) {
    final gaps = errors.map((e) => e.tiltGap(key)).toList();
    final overFive = gaps.where((d) => d > 5).length;
    print('${key.label}(도) ${stats(gaps)} · 5도 초과 $overFive/${errors.length}');
  }
}

void main() {
  final truth = {
    for (final row in readRows('data/poses.json')) row['id'] as int: row,
  };
  final results = readRows('results/validation/joints.json');
  if (truth.length != 49 || results.length != 98) {
    throw StateError('전체 표본 수가 다릅니다.');
  }
  for (final mode in ['full', 'box']) {
    summarize(results, truth, mode);
  }
}
