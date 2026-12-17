import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gyman/core/theme/app_theme.dart';
import 'package:gyman/core/router/app_router.dart';
import 'package:gyman/domain/models/enums.dart';
import 'package:gyman/features/trainer/booking/working_hours_repository.dart';

import 'redesign_samples.dart';

const reviewFrame = Key('화면 검증');
const _export = bool.fromEnvironment('EXPORT_REVIEW');

// 테스트 기본 글꼴로는 한글 줄바꿈과 두 톤 아이콘의 앞뒤 도형을 검증할 수 없다.
Future<void> loadReviewFonts() async {
  // 웹 테스트는 브라우저의 글꼴 로더를 사용한다. 호스트용 FontLoader는 완료되지 않는다.
  if (kIsWeb) return;
  for (final entry in {
    'Pretendard': 'assets/fonts/PretendardVariable.ttf',
    'MaterialIcons': 'fonts/MaterialIcons-Regular.otf',
    'packages/phosphor_icons/PhosphorRegular':
        'packages/phosphor_icons/lib/fonts/Phosphor.ttf',
    'packages/phosphor_icons/PhosphorFill':
        'packages/phosphor_icons/lib/fonts/Phosphor-Fill.ttf',
    'packages/phosphor_icons/PhosphorDuotone':
        'packages/phosphor_icons/lib/fonts/Phosphor-Duotone.ttf',
  }.entries) {
    await (FontLoader(entry.key)..addFont(rootBundle.load(entry.value))).load();
  }
}

// 비교용 이미지는 명시적으로 요청한 경우에만 빌드 디렉터리에 출력한다.
Future<void> captureReview(WidgetTester tester, String name) async {
  if (!_export) return;
  final boundary = tester.renderObject<RenderRepaintBoundary>(
    find.byKey(reviewFrame),
  );
  await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: 1.4);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    await Directory('build/review').create(recursive: true);
    await File(
      'build/review/$name.png',
    ).writeAsBytes(data!.buffer.asUint8List());
  });
}

/// 화면을 직접 여는 테스트와 별개로, 실제 역할별 라우터와 하단 탭을 통과한다.
Future<void> openReviewApp(
  WidgetTester tester,
  UserRole role, {
  double width = 390,
  double scale = 1,
  bool dark = false,
  bool isAdmin = false,
  int pendingReviews = 0,
  WorkingHoursRepository? hours,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = Size(width, 844);
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: samples(
        role: role,
        isAdmin: isAdmin,
        pendingReviews: pendingReviews,
        hours: hours,
      ),
      child: Consumer(
        builder: (_, ref, _) => RepaintBoundary(
          key: reviewFrame,
          child: MaterialApp.router(
            debugShowCheckedModeBanner: false,
            theme: dark ? AppTheme.dark : AppTheme.light,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: TextScaler.linear(scale)),
              child: child!,
            ),
            routerConfig: ref.watch(appRouterProvider),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}
