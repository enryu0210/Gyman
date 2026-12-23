import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gyman/domain/models/enums.dart';
import 'package:gyman/features/trainer/ai_review/ai_review_providers.dart';
import 'package:gyman/features/trainer/ai_review/ai_review_repository.dart';
import 'package:gyman/features/trainer/ai_review/ai_review_screen.dart';

class _Review extends Fake implements AiReviewRepository {
  bool transferred = false;
  int calls = 0;
  final waiting = Completer<void>();
  final pending = [
    MessageDraft(
      id: 'original',
      memberId: 'member',
      memberName: '한회원',
      triggerType: 'pre_session',
      content: '내일 23시 수업입니다.',
      status: NotificationStatus.draft,
      aiGenerated: false,
      scheduledFor: DateTime.utc(2026, 12, 17, 11),
      createdAt: DateTime.utc(2026, 12, 17),
    ),
  ];

  @override
  Future<void> approveAndSend(String id, {String? reviewedContent}) async {
    calls++;
    await waiting.future;
    pending.clear();
    if (transferred) throw const ReviewChanged();
  }
}

Future<void> _open(WidgetTester tester, _Review repo) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        aiReviewRepositoryProvider.overrideWithValue(repo),
        pendingMessagesProvider.overrideWith((ref) async => [...repo.pending]),
      ],
      child: const MaterialApp(home: AiReviewScreen()),
    ),
  );
  await tester.pumpAndSettle();
  expect(find.textContaining('12월 17일 20:00'), findsOneWidget);
  await tester.tap(find.text('한회원'));
  await tester.pumpAndSettle();
  expect(find.text('메시지 검수'), findsOneWidget);
  final send = find.text('승인하고 발송');
  await tester.ensureVisible(send);
  await tester.tap(send);
  await tester.pump();
}

void main() {
  testWidgets('한국 시각을 표시하고 응답을 기다리는 동안 이중 발송을 막는다', (tester) async {
    final repo = _Review();
    await _open(tester, repo);
    expect(
      tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
      isNull,
    );
    expect(repo.calls, 1);
    repo.waiting.complete();
    await tester.pumpAndSettle();
    expect(find.text('회원에게 발송되었습니다.'), findsOneWidget);
    expect(find.text('검수할 메시지가 없습니다'), findsOneWidget);
  });

  testWidgets('이전 담당자의 검수 창은 인계 후 닫히고 성공 안내를 띄우지 않는다', (tester) async {
    final repo = _Review()..transferred = true;
    await _open(tester, repo);
    repo.waiting.complete();
    await tester.pumpAndSettle();
    expect(find.text('메시지 검수'), findsNothing);
    expect(find.text('회원에게 발송되었습니다.'), findsNothing);
    expect(find.text(const ReviewChanged().toString()), findsOneWidget);
    expect(find.text('검수할 메시지가 없습니다'), findsOneWidget);
  });
}
