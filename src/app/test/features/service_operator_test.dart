import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gyman/features/admin/support/deletion_reasons_screen.dart';
import 'package:gyman/features/admin/support/support_inbox_providers.dart';
import 'package:gyman/features/admin/support/support_inbox_repository.dart';
import 'package:gyman/features/admin/support/support_inbox_screen.dart';

void main() {
  for (final operator in [false, true]) {
    testWidgets('운영 권한에 따라 문의 범위와 탈퇴 사유를 구분한다 (운영 권한 $operator)', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(320, 640));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final permission = StateProvider((_) => operator);
      var reads = 0;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            serviceOperatorProvider.overrideWith(
              (ref) => ref.watch(permission),
            ),
            supportInquiriesProvider.overrideWith(
              (_) async => [
                SupportInquiry(
                  id: 'ticket',
                  centerId: operator ? null : 'studio',
                  userId: null,
                  role: 'member',
                  message: '연결을 도와주세요.',
                  appVersion: '1.0.0',
                  status: 'open',
                  createdAt: DateTime(2026, 12, 17),
                  handledAt: null,
                ),
              ],
            ),
            recentDeletionReasonsProvider.overrideWith((_) async {
              reads++;
              return [
                (
                  reason: 'privacy',
                  detail: '앱 사용 중단',
                  createdAt: DateTime(2026, 12, 17),
                ),
              ];
            }),
          ],
          child: const MaterialApp(home: SupportInboxScreen()),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('연결을 도와주세요.'), findsOneWidget);
      expect(find.text('센터 미확인'), operator ? findsOneWidget : findsNothing);
      expect(find.byTooltip('탈퇴 사유'), operator ? findsOneWidget : findsNothing);
      expect(reads, 0);
      if (!operator) return;

      await tester.tap(find.byTooltip('탈퇴 사유'));
      await tester.pumpAndSettle();
      expect(find.text('개인정보가 걱정돼요'), findsOneWidget);
      expect(find.text('앱 사용 중단'), findsOneWidget);
      expect(reads, 1);
      // 다른 계정으로 전환하면 이전 화면의 상세 기록도 즉시 숨겨야 한다.
      final context = tester.element(find.byType(DeletionReasonsScreen));
      ProviderScope.containerOf(
        context,
        listen: false,
      ).read(permission.notifier).state = false;
      await tester.pumpAndSettle();
      expect(find.text('앱 사용 중단'), findsNothing);
      expect(find.text('서비스 운영자만 볼 수 있습니다.'), findsOneWidget);
    });
  }
}
