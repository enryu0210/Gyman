import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gyman/core/router/app_router.dart';
import 'package:gyman/core/widgets/async_state_views.dart';
import 'package:gyman/main.dart';
import 'package:go_router/go_router.dart';

/// 앱 전체를 감싸야 하단 탭뿐 아니라 팝업과 바텀 시트도 원래 모습으로 함께 찍힌다.
class Capture {
  Capture(this.tester, this.folder);
  final WidgetTester tester;
  final String folder;
  final frame = GlobalKey();
  late final GoRouter router;

  Future<void> open(List<Override> data) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: data,
        child: RepaintBoundary(key: frame, child: const GymanApp()),
      ),
    );
    await settle();
    router = ProviderScope.containerOf(
      frame.currentContext!,
    ).read(appRouterProvider);
  }

  Future<void> settle() async {
    // 로딩 화면이나 예외 화면이 정상 캡처로 남지 않게 한다.
    await tester.pumpAndSettle(
      const Duration(milliseconds: 100),
      EnginePhase.sendSemanticsUpdate,
      const Duration(seconds: 8),
    );
    expect(tester.takeException(), isNull);
  }

  Future<void> route(String path, {bool tab = false}) async {
    if (tab) {
      router.go(path);
    } else {
      unawaited(router.push<void>(path));
    }
    await settle();
  }

  Future<void> tap(String text) async {
    final item = find.text(text).last;
    await tester.ensureVisible(item);
    await settle();
    await tester.tap(item);
    await settle();
  }

  Future<void> back({String? sheetItem}) async {
    Navigator.of(
      tester.element(
        sheetItem == null ? find.byType(Scaffold).last : find.text(sheetItem),
      ),
      rootNavigator: sheetItem == null,
    ).pop();
    await settle();
  }

  Future<void> scrollTo(String title) async {
    final target = find.text(title);
    final scroll = find.byType(Scrollable).first;
    await tester.scrollUntilVisible(
      target,
      350,
      scrollable: scroll,
      maxScrolls: 12,
    );
    await settle();
    await Scrollable.ensureVisible(tester.element(target), alignment: 0.04);
    await settle();
  }

  Future<void> shot(String name) async {
    await settle();
    expect(find.byType(AppErrorView), findsNothing, reason: name);
    expect(find.byType(AppLoadingView), findsNothing, reason: name);
    expect(find.byType(ErrorWidget), findsNothing, reason: name);
    final boundary =
        frame.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final file = File('build/gallery/$folder/$name.png');
    await tester.runAsync(() async {
      // 모바일 논리 픽셀을 3배로 렌더링해 확대 시에도 작은 글자를 읽을 수 있다.
      final image = await boundary.toImage(pixelRatio: 3);
      try {
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        if (bytes == null) throw StateError('이미지 변환 실패 $name');
        await file.parent.create(recursive: true);
        await file.writeAsBytes(bytes.buffer.asUint8List(), flush: true);
      } finally {
        image.dispose();
      }
    });
    expect(tester.takeException(), isNull);
  }
}
