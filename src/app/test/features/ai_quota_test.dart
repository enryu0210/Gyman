import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gyman/features/trainer/ai_review/ai_message_card.dart';
import 'package:gyman/features/trainer/ai_review/ai_quota.dart';
import 'package:gyman/features/trainer/ai_review/ai_review_repository.dart';

AiQuota _quota(int left, {bool minute = false, bool summer = false}) =>
    AiQuota.fromJson({
      'limit': 20,
      'remaining': left,
      'resetsAt': summer ? '2026-07-01T07:00:00Z' : '2026-12-01T08:00:00Z',
      'retryAt': minute ? '2026-11-30T18:00:00Z' : null,
    });

Future<void> _open(
  WidgetTester tester,
  Future<AiQuota> Function() status,
) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [aiQuotaProvider.overrideWith((_) => status())],
      child: const MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: SizedBox(
              width: 340,
              child: AiMessageCard(memberId: 'id', memberName: '테스트'),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('빠른 작성 선택을 안내 창과 공유하고 새 호출이 없다고 표시한다', (tester) async {
    await _open(tester, () async => _quota(14));
    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    expect(find.textContaining('새 호출은 없어요'), findsOneWidget);
    await tester.tap(find.text('AI 초안 생성'));
    await tester.pumpAndSettle();
    expect(tester.widget<Switch>(find.byType(Switch).last).value, isTrue);
    expect(tester.takeException(), isNull);
  });

  test('빠른 작성은 한도 차단이나 기존 초안 재조회로 안내하지 않는다', () {
    for (final source in ['instant', 'cached']) {
      final result = AiDraftResult.fromJson({
        'noteId': 'id',
        'source': source,
        'fallback': source == 'instant',
      });
      expect(
        result.feedback('새 초안'),
        contains(source == 'instant' ? '빠른 작성' : '공통 문장'),
      );
    }
  });

  testWidgets('남은 횟수와 한국 갱신 시각을 표시한다', (tester) async {
    await _open(tester, () async => _quota(14));
    expect(find.textContaining('20회 중 약 14회 남음'), findsOneWidget);
    expect(find.textContaining('17시 갱신'), findsOneWidget);
    expect(find.text('AI 초안 생성'), findsOneWidget);
    expect(_quota(0, summer: true).resetTime, '16시');
  });

  testWidgets('한도가 없어도 선택한 말투로 기본 초안을 요청할 수 있다', (tester) async {
    await _open(tester, () async => _quota(0));
    expect(find.textContaining('오늘 한도를'), findsOneWidget);
    await tester.tap(find.text('기본 안내 초안'));
    await tester.pumpAndSettle();
    expect(find.text('기본 문구로 생성'), findsOneWidget);
    expect(find.text('톤'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('일시 제한은 남은 횟수를 0으로 바꾸지 않는다', (tester) async {
    await _open(tester, () async => _quota(10, minute: true));
    expect(find.textContaining('약 10회 남음'), findsOneWidget);
    expect(find.textContaining('잠시 AI 사용이 제한'), findsOneWidget);
    expect(find.text('기본 코칭 가이드'), findsOneWidget);
  });

  testWidgets('조회 오류는 소진으로 오인하지 않고 바로 다시 확인할 수 있다', (tester) async {
    var calls = 0;
    await _open(tester, () async {
      if (calls++ == 0) throw StateError('테스트');
      return _quota(6);
    });
    expect(find.textContaining('오늘 한도를'), findsNothing);
    await tester.tap(find.text('AI 잔여 횟수 다시 확인'));
    await tester.pumpAndSettle();
    expect(find.textContaining('약 6회 남음'), findsOneWidget);
  });

  test('기본 문구 재사용과 새 초안 생성을 구분한다', () {
    final result = AiDraftResult.fromJson({
      'noteId': 'id',
      'fallback': true,
      'reused': true,
    });
    expect(result.feedback('새 초안'), contains('기존 기본 문구'));
  });
}
