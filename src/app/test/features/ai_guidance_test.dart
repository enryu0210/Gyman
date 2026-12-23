import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gyman/features/legal/legal_content.dart';
import 'package:gyman/features/member/ai_consent/ai_consent_setting_tile.dart';
import 'package:gyman/features/member/ai_consent/member_ai_consent_providers.dart';
import 'package:gyman/features/member/ai_consent/member_ai_consent_repository.dart';
import 'package:gyman/features/trainer/ai_review/ai_message_card.dart';
import 'package:gyman/features/trainer/ai_review/ai_review_providers.dart';
import 'package:gyman/features/trainer/ai_review/ai_review_repository.dart';
import 'package:gyman/features/trainer/ai_review/renewal_pitch_dialog.dart';

class _Guidance extends Fake implements AiReviewRepository {
  final coaching = Completer<AiDraftResult>();
  int coachingCalls = 0;
  bool refuse = false;
  bool saveFails = false;
  bool transferred = false;
  final saved = <String>[];
  final sent = <String?>[];

  @override
  Future<AiDraftResult> generateRenewalPitch({
    bool instant = false,
    required String memberId,
    String? contractId,
  }) async {
    expect(memberId, 'member');
    expect(contractId, 'contract');
    if (refuse) {
      throw AiGenerationException(
        code: 'consent_required',
        message: 'AI 사용에 동의하지 않았습니다.',
      );
    }
    return const AiDraftResult(draftId: 'draft', content: '재등록 초안');
  }

  @override
  Future<AiDraftResult> generateCoachingDraft({
    bool instant = false,
    required String memberId,
  }) {
    expect(memberId, 'member');
    coachingCalls++;
    return coaching.future;
  }

  @override
  Future<void> editContent({
    required String id,
    required String content,
  }) async {
    expect(id, 'draft');
    if (saveFails) throw Exception('테스트 저장 실패');
    saved.add(content);
  }

  @override
  Future<void> approveAndSend(String id, {String? reviewedContent}) async {
    expect(id, 'draft');
    if (transferred) throw const ReviewChanged();
    sent.add(reviewedContent);
  }
}

Future<void> _tap(WidgetTester tester, String label) async {
  final button = find.text(label);
  await tester.ensureVisible(button);
  await tester.tap(button);
  await tester.pumpAndSettle();
}

// 홈에서 처음 누를 때처럼 검수 화면을 미리 열지 않고 생성한다.
Future<void> _open(
  WidgetTester tester,
  _Guidance repo, {
  bool coaching = false,
}) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [aiReviewRepositoryProvider.overrideWithValue(repo)],
      child: MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => coaching
                ? const AiMessageCard(memberId: 'member', memberName: '테스트')
                : TextButton(
                    onPressed: () => showRenewalPitchDialog(
                      context,
                      memberId: 'member',
                      memberName: '테스트',
                      contractId: 'contract',
                    ),
                    child: const Text('재등록 알림'),
                  ),
          ),
        ),
      ),
    ),
  );
  if (coaching) return;
  await _tap(tester, '재등록 알림');
  await _tap(tester, '분석하고 생성');
}

void main() {
  test('처리방침은 공통 문구와 회원별 기록의 처리 위치를 구분한다', () {
    final policy = LegalDoc.privacy.body;
    expect(policy, contains('미리 정한 공통 문장 작성 요청만'));
    expect(policy, contains('건강정보, 사진과 영상을 외부 AI에 보내지 않습니다'));
    expect(policy, isNot(contains('이름을 마스킹 처리한 수업 기록')));
  });

  for (final optedOut in [false, true]) {
    testWidgets('회원 설정은 외부 전송 제한과 실제 사용 상태를 함께 표시한다 (거부 $optedOut)', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(320, 640));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            myAiConsentProvider.overrideWith(
              (ref) async => MemberAiConsentState(
                trainerRecorded: true,
                memberOptedOut: optedOut,
              ),
            ),
          ],
          child: const MaterialApp(
            home: Scaffold(body: AiConsentSettingTile()),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('건강정보는 보내지 않습니다'), findsOneWidget);
      expect(find.textContaining(optedOut ? '거부함' : '사용 중'), findsOneWidget);
      expect(
        tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value,
        !optedOut,
      );
    });
  }

  testWidgets('미동의 사유를 표시하고 재시도 후에도 검수 전까지 발송하지 않는다', (tester) async {
    final repo = _Guidance()..refuse = true;
    await _open(tester, repo);
    expect(find.text('AI 사용에 동의하지 않았습니다.'), findsOneWidget);
    expect(find.text('승인하고 발송'), findsNothing);
    expect(find.textContaining('회원이 AI 사용을 거부한 경우'), findsOneWidget);
    repo.refuse = false;
    await _tap(tester, '다시 시도');
    expect(find.text('재등록 초안'), findsOneWidget);
    expect(repo.sent, isEmpty);
  });

  testWidgets('공백 발송을 막고 수정한 본문과 승인을 한 번에 저장한다', (tester) async {
    final repo = _Guidance();
    await _open(tester, repo);
    await tester.enterText(find.byType(TextField), '   ');
    await _tap(tester, '승인하고 발송');
    expect(find.text('안내 문구를 입력해 주세요.'), findsOneWidget);
    expect(repo.sent, isEmpty);
    await tester.enterText(find.byType(TextField), '검수 완료 문구');
    await _tap(tester, '승인하고 발송');
    expect(repo.sent, ['검수 완료 문구']);
    expect(repo.saved, isEmpty);
    expect(find.text('재등록 유도 멘트를 회원에게 발송했습니다.'), findsOneWidget);
  });

  testWidgets('보관 실패 시 편집한 본문을 유지하고 재시도만 성공으로 표시한다', (tester) async {
    final repo = _Guidance()..saveFails = true;
    await _open(tester, repo);
    await tester.enterText(find.byType(TextField), '내가 고친 문구');
    await _tap(tester, '검수함에 보관');
    expect(find.text('AI 검수함에 보관했습니다.'), findsNothing);
    expect(find.text('내가 고친 문구'), findsOneWidget);
    expect(find.textContaining('처리 결과를 확인하지 못했습니다'), findsOneWidget);
    repo.saveFails = false;
    await _tap(tester, '검수함에 보관');
    expect(repo.saved, ['내가 고친 문구']);
    expect(repo.sent, isEmpty);
    expect(find.text('AI 검수함에 보관했습니다.'), findsOneWidget);
  });

  testWidgets('인계된 회원의 재등록 창에서 성공 안내를 띄우지 않는다', (tester) async {
    final repo = _Guidance()..transferred = true;
    await _open(tester, repo);
    await _tap(tester, '승인하고 발송');
    expect(repo.sent, isEmpty);
    expect(find.text(const ReviewChanged().toString()), findsOneWidget);
    expect(find.byType(AlertDialog), findsNothing);
  });

  testWidgets('코칭 가이드 연속 탭을 막고 검수함으로 안내한다', (tester) async {
    final repo = _Guidance();
    await _open(tester, repo, coaching: true);
    final button = find.text('AI 코칭 가이드');
    await tester.tap(button);
    await tester.pump();
    await tester.tap(button);
    expect(repo.coachingCalls, 1);
    repo.coaching.complete(
      const AiDraftResult(draftId: 'guide', content: '코칭 초안'),
    );
    await tester.pumpAndSettle();
    expect(find.text('AI 코칭 가이드가 검수 큐에 추가되었습니다.'), findsOneWidget);
    expect(repo.sent, isEmpty);
  });

  testWidgets('코칭 근거가 부족할 때는 사유만 표시한다', (tester) async {
    final repo = _Guidance();
    await _open(tester, repo, coaching: true);
    await tester.tap(find.text('AI 코칭 가이드'));
    repo.coaching.completeError(
      AiGenerationException(code: 'no_coaching_data', message: '코칭 근거가 없습니다.'),
    );
    await tester.pumpAndSettle();
    expect(find.text('코칭 근거가 없습니다.'), findsOneWidget);
    expect(find.text('AI 검수'), findsNothing);
  });
}
