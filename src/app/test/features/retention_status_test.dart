import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gyman/features/operator/retention_status.dart';

void main() {
  testWidgets('파기 상태 조회 실패를 정상으로 표시하지 않고 다시 확인한다', (tester) async {
    var attempt = 0;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          retentionHealthProvider.overrideWith((_) async {
            if (attempt++ == 0) throw StateError('조회 실패');
            return {
              'expired': 2,
              'departed': 1,
              'delayed': true,
              'started_at': '2026-12-22T22:00:00Z',
            };
          }),
        ],
        child: const MaterialApp(home: Scaffold(body: RetentionStatus())),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('다시 확인'));
    await tester.pumpAndSettle();
    expect(find.textContaining('12-23 07:00'), findsOneWidget);
    expect(find.textContaining('만료 후 잔존 2건 · 탈퇴 후 잔존 1건'), findsOneWidget);
  });
}
