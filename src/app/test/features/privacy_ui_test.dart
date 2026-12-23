import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gyman/core/config/app_info.dart';
import 'package:gyman/features/auth/auth_providers.dart';
import 'package:gyman/features/auth/login_screen.dart';
import 'package:gyman/features/legal/legal_content.dart';
import 'package:gyman/features/legal/legal_screen.dart';
import 'package:gyman/features/settings/delete_account_dialog.dart';
import 'package:gyman/domain/models/member.dart';
import 'package:gyman/features/trainer/member/add_member_dialog.dart';
import 'package:gyman/features/trainer/member/edit_member_dialog.dart';

void main() {
  for (final doc in LegalDoc.values) {
    testWidgets('${doc.title} 본문에 운영자·이메일이 실제로 표시된다', (tester) async {
      await tester.pumpWidget(MaterialApp(home: LegalScreen(doc: doc)));
      final text = tester
          .widget<SelectableText>(find.byType(SelectableText))
          .data!;
      expect(text, contains(kOperatorName));
      expect(text, contains(kOperatorContact));
      expect(text, isNot(contains('{{')));
    });
  }

  testWidgets('처리방침과 탈퇴 확인창이 AI 원본과 남는 안내 본문을 구별한다', (tester) async {
    final privacy = LegalDoc.privacy.body;
    expect(privacy, contains('AI에 보내는 요청 원문을 저장하지 않습니다'));
    expect(privacy, contains('생성 후 30일'));
    expect(privacy, contains('호출 이력을 즉시 삭제'));
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showDeleteAccountDialog(context),
                child: const Text('확인창 열기'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('확인창 열기'));
    await tester.pumpAndSettle();
    expect(find.textContaining('AI 안내 초안의 별도 원본과 호출 이력'), findsOneWidget);
    expect(find.textContaining('안내 본문과 검수·발송·읽음 기록'), findsOneWidget);
  });

  testWidgets('필수 동의 두 개만으로 가입할 수 있고 건강정보는 기본 미선택이다', (tester) async {
    // 회원가입 버튼의 활성 조건을 확인한다. 실제 계정 생성은 별도 통합 테스트에서 수행한다.
    await tester.pumpWidget(
      ProviderScope(
        overrides: [isSupabaseReadyProvider.overrideWithValue(true)],
        child: const MaterialApp(home: LoginScreen()),
      ),
    );
    await tester.pumpAndSettle();
    final switchMode = find.text('회원이신가요? 회원가입');
    await tester.ensureVisible(switchMode);
    await tester.tap(switchMode);
    await tester.pumpAndSettle();

    bool enabled() =>
        tester
            .widget<FilledButton>(find.widgetWithText(FilledButton, '회원가입'))
            .onPressed !=
        null;
    expect(enabled(), isFalse);
    for (final index in [0, 1]) {
      final box = find.byType(Checkbox).at(index);
      await tester.ensureVisible(box);
      await tester.tap(box);
      await tester.pumpAndSettle();
      expect(enabled(), index == 1);
    }
    expect(tester.widget<Checkbox>(find.byType(Checkbox).last).value, isFalse);
  });

  for (final confirmed in [false, true]) {
    testWidgets('기존 회원 수정에서 확인 기록이 없을 때만 동의를 다시 묻는다 (확인 $confirmed)', (
      tester,
    ) async {
      final member = Member(
        id: 'test',
        name: '기존 회원',
        createdAt: DateTime(2026, 7, 1),
        offlineConsentConfirmedAt: confirmed ? DateTime(2026, 12, 17) : null,
      );
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: Builder(
              builder: (context) => Scaffold(
                body: TextButton(
                  onPressed: () => showEditMemberDialog(context, member),
                  child: const Text('회원 수정'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('회원 수정'));
      await tester.pumpAndSettle();
      expect(
        find.text('개인정보 수집·이용 동의 확인 기록 없음'),
        confirmed ? findsNothing : findsOneWidget,
      );
    });
  }

  testWidgets('미가입 회원 추가는 트레이너가 동의를 확인한 후에만 허용한다', (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => showAddMemberDialog(context),
                child: const Text('열기'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('열기'));
    await tester.pumpAndSettle();
    final add = find.widgetWithText(FilledButton, '추가');
    expect(tester.widget<FilledButton>(add).onPressed, isNull);
    final checkbox = find.byType(Checkbox);
    await tester.ensureVisible(checkbox);
    await tester.tap(checkbox);
    await tester.pumpAndSettle();
    expect(tester.widget<FilledButton>(add).onPressed, isNotNull);
  });
}
