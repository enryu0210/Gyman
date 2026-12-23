import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gyman/domain/coaching_cue.dart';
import 'package:gyman/domain/models/enums.dart';
import 'package:gyman/domain/models/member_condition.dart';
import 'package:gyman/domain/movement_pattern.dart';
import 'package:gyman/features/coaching/coaching_providers.dart';
import 'package:gyman/features/member/home/member_condition_summary.dart';
import 'package:gyman/features/member/self_log/self_log_editor_dialog.dart';
import 'package:gyman/features/settings/sensitive_consent.dart';
import 'package:gyman/features/trainer/member_card/member_note_providers.dart';
import 'package:gyman/features/trainer/member_card/member_note_repository.dart';
import 'package:gyman/features/trainer/member_card/member_notes_card.dart';
import 'package:gyman/features/trainer/member_card/memo_condition_text.dart';

MemberCondition _condition(
  String? text, {
  bool active = true,
  bool medical = false,
}) {
  final day = DateTime(2026, 12, 17);
  return MemberCondition(
    id: 'test',
    memberId: 'm',
    code: 'custom',
    label: medical ? '회원 제공 항목' : '준비 동작',
    source: medical
        ? ConditionSource.medical
        : ConditionSource.trainerObservation,
    memberNote: text,
    // 조회에서 실수로 값이 섞이더라도 화면에서는 공개 문구만 사용해야 한다.
    trainerNote: '트레이너 전용 문구',
    active: active,
    createdAt: day,
    updatedAt: day,
  );
}

Future<void> _summary(
  WidgetTester tester,
  Future<List<MemberCondition>> Function() load,
) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [myConditionsProvider.overrideWith((ref) => load())],
      child: const MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(child: MemberConditionSummary()),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('좁은 홈에서는 체형 설명을 접고 공개한 활성 항목과 출처만 노출한다', (tester) async {
    await tester.binding.setSurfaceSize(const Size(320, 640));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await _summary(
      tester,
      () async => [
        _condition('  준비 동작 안내  '),
        _condition('공유한 설명', medical: true),
        _condition('해제한 설명', active: false),
        _condition(null),
        _condition('   '),
      ],
    );
    expect(find.text('설명 2건'), findsOneWidget);
    expect(find.text('준비 동작 안내'), findsNothing);
    await tester.tap(find.text('트레이너가 공유한 체형 설명'));
    await tester.pumpAndSettle();
    for (final label in ['준비 동작 안내', '공유한 설명', '회원이 제공한 진단 이력', '트레이너 관찰']) {
      expect(find.text(label), findsOneWidget);
    }
    expect(find.text('트레이너 전용 문구'), findsNothing);
    expect(find.text('해제한 설명'), findsNothing);
  });

  testWidgets('조회 오류는 다른 홈 기능을 막지 않고 재시도하며 빈 설명은 카드를 숨긴다', (tester) async {
    int attempts = 0;
    await _summary(tester, () async {
      if (++attempts == 1) throw StateError('통신 오류');
      return [_condition('  '), _condition(null)];
    });
    await tester.tap(find.byTooltip('체형 설명 다시 불러오기'));
    await tester.pumpAndSettle();
    expect(attempts, 2);
    expect(find.byType(Card), findsNothing);
  });

  for (final agreed in [true, false]) {
    testWidgets('개인 운동에서 동의한 경우에만 해당 동작의 설명을 한 번 표시한다 (동의 $agreed)', (
      tester,
    ) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            mySensitiveConsentProvider.overrideWith(
              (ref) async => SensitiveConsent(
                userId: 'member',
                revision: 1,
                version: agreed ? '2026-08-10' : null,
                agreedAt: agreed ? DateTime(2026, 12, 1) : null,
                withdrawnAt: agreed ? null : DateTime(2026, 12, 22),
              ),
            ),
            myConditionsProvider.overrideWith(
              (ref) async => [_condition('공유된 준비 동작')],
            ),
            coachingRulesProvider.overrideWith(
              (ref) async => [
                for (final pattern in [
                  MovementPattern.hinge,
                  MovementPattern.squat,
                ])
                  CoachingRule(
                    id: pattern.code,
                    conditionCode: 'custom',
                    pattern: pattern,
                    action: CueAction.focus,
                    cue: pattern.label,
                    detail: '비공개 상세',
                  ),
              ],
            ),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (context) => TextButton(
                  onPressed: () => showSelfLogEditorDialog(context),
                  child: const Text('기록 열기'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('기록 열기'));
      await tester.pumpAndSettle();
      final workout = find.byType(TextField).first;
      await tester.enterText(workout, '스쿼트 데드리프트');
      await tester.pumpAndSettle();
      expect(find.text('공유된 준비 동작'), agreed ? findsOneWidget : findsNothing);
      expect(find.text('비공개 상세'), findsNothing);
      expect(find.text('트레이너 전용 문구'), findsNothing);
      await tester.enterText(workout, '산책');
      await tester.pumpAndSettle();
      expect(find.text('공유된 준비 동작'), findsNothing);
    });
  }

  test('컨디션 코드만 번역하고 운동 이름과 자유 입력을 보존한다', () {
    expect(localizeMemoConditions('컨디션 GOOD, 컨디션: bad'), '컨디션 좋음, 컨디션: 나쁨');
    expect(localizeMemoConditions('컨디션(normal)'), '컨디션(보통)');
    const custom = 'Good morning, 컨디션은 normality, 컨디션: Good Morning, 컨디션 피곤함';
    expect(localizeMemoConditions(custom), custom);
  });

  testWidgets('기존 AI 초안과 확정 메모의 컨디션은 한글로 표시하고 수동 메모는 그대로 둔다', (tester) async {
    const original = '컨디션은 `normal` 상태로 확인됨.';
    final notes = [
      for (final source in [
        NoteSource.aiDraft,
        NoteSource.aiConfirmed,
        NoteSource.manual,
      ])
        MemberNote(
          id: source.name,
          memberId: 'm',
          source: source,
          content: original,
          sourceSessionId: null,
          confirmedAt: null,
          createdAt: DateTime(2026),
        ),
    ];
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          notesForMemberProvider('m').overrideWith((ref) async => notes),
        ],
        child: const MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: MemberNotesCard(memberId: 'm', memberName: '테스트'),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('컨디션은 보통 상태로 확인됨.'), findsNWidgets(2));
    expect(find.text(original), findsOneWidget);
    expect(notes.first.content, original);
  });
}
