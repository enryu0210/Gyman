import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gyman/domain/photo_joints.dart';
import 'package:gyman/domain/posture_metrics.dart';
import 'package:gyman/features/body_photos/joint_board.dart';
import 'package:gyman/features/body_photos/joint_editor.dart';

void main() {
  // 건강정보가 포함되지 않은 1픽셀 이미지로 웹 디코더의 실측 크기 경로를 확인한다.
  final data = base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
  );
  testWidgets('AI 호출 없이 압축된 사진의 크기를 읽을 수 있다', (tester) async {
    final pose = await tester.runAsync(() => emptyPose(data));
    expect(pose!.imageWidth, 1);
    expect(pose.imageHeight, 1);
    expect(pose.points, isEmpty);
  });

  testWidgets('좁은 화면의 빈 여백 무시, 네 점 표시, 이동, 확대와 한 단계 취소', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 680);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    const empty = PoseSnapshot(imageWidth: 300, imageHeight: 600, points: {});
    await tester.pumpWidget(
      MaterialApp(
        home: JointEditor(initial: empty, jpeg: data),
      ),
    );
    await tester.pumpAndSettle();
    final target = find.byType(JointBoard);
    JointBoard board() => tester.widget<JointBoard>(target);
    final box = tester.getRect(target);
    final height = box.height;
    Offset pos(double x, double y) =>
        box.center + Offset((x - 0.5) * height / 2, (y - 0.5) * height);
    await tester.tapAt(box.topLeft + const Offset(2, 50));
    await tester.pump();
    expect(board().pose.points, isEmpty);
    for (final x in [
      pos(0.3, 0.3),
      pos(0.7, 0.3),
      pos(0.4, 0.6),
      pos(0.6, 0.6),
    ]) {
      await tester.tapAt(x);
      await tester.pump();
    }
    expect(board().pose.points.length, 4);
    final key = jointOrder.first;
    expect(board().pose[key]!.x, closeTo(0.3, 0.001));
    final gesture = await tester.startGesture(pos(0.3, 0.3));
    for (var i = 0; i < 8; i++) {
      await gesture.moveBy(const Offset(0, 6));
      await tester.pump(const Duration(milliseconds: 25));
    }
    await gesture.up();
    await tester.pump();
    expect(board().pose[key]!.y, closeTo(0.3 + 48 / height, 0.003));
    await tester.tap(find.byTooltip('한 단계 취소'));
    await tester.pumpAndSettle();
    expect(board().pose[key]!.y, closeTo(0.3, 0.001));
    // 화면 끝에서 자동으로 제한되는 이동량과 분리해 중앙 기준 확대를 검사한다.
    await tester.tapAt(box.center);
    await tester.pump();
    await tester.tap(find.byTooltip('사진 확대'));
    await tester.pumpAndSettle();
    await tester.tapAt(box.center + const Offset(16, 0));
    await tester.pump();
    // 확대된 표시 영역의 가운데를 기준으로 좌표를 다시 복원한다.
    expect(board().pose[key]!.x, closeTo(0.5 + 16 / (height * 0.8), 0.003));
    await tester.tap(find.byTooltip('처음으로'));
    await tester.pumpAndSettle();
    expect(board().pose.points, isEmpty);
    expect(tester.takeException(), isNull);
  });
}
