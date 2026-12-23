import 'package:flutter_test/flutter_test.dart';
import 'package:gyman/domain/models/enums.dart';
import 'package:gyman/features/admin/ai_usage/ai_usage.dart';
import 'package:gyman/features/admin/ai_usage/ai_usage_repository.dart';
import 'package:gyman/features/trainer/ai_review/ai_quota.dart';
import 'package:gyman/features/trainer/ai_review/ai_review_repository.dart';
import 'package:gyman/features/trainer/member_card/member_note_repository.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

Future<CenterAiUsage> _usage(SupabaseClient coach) async {
  final trainer = coach.auth.currentUser!.id;
  final manager = await coach
      .from('admin_profiles')
      .select('center_id')
      .eq('user_id', trainer)
      .single();
  return AiUsageRepository(coach, (
    userId: trainer,
    centerId: manager['center_id'] as String,
    isServiceOperator: false,
  )).load(null);
}

Future<AiQuota> _quota(SupabaseClient client) async => AiQuota.fromJson(
  await client.rpc('ai_quota_status') as Map<String, dynamic>,
);

Future<AiDraftResult> checkRepeatedDraft(
  SupabaseClient coach,
  String memberId,
) async {
  final review = AiReviewRepository(coach);
  Future<AiDraftResult> request() =>
      review.generateMessageDraft(memberId: memberId, triggerType: 'manual');
  final before = await _quota(coach);
  final usageBefore = (await _usage(coach)).total;
  // 별도 탭에서 거의 동시에 눌러도 처리 중 안내 또는 같은 초안만 받을 수 있다.
  final results = await Future.wait(
    List.generate(2, (_) async {
      try {
        return await request();
      } on AiGenerationException catch (e) {
        expect(e.code, 'duplicate_request');
        return null;
      }
    }),
  );
  final created = results.whereType<AiDraftResult>().singleWhere(
    (r) => !r.reused,
  );
  expect(created.fallback, isFalse);
  // 같은 회원 번호를 대문자로 보내도 DB가 확인한 동일한 회원으로 간주한다.
  final saved = await review.generateMessageDraft(
    memberId: memberId.toUpperCase(),
    triggerType: 'manual',
  );
  expect(saved.reused, isTrue);
  expect(saved.draftId, created.draftId);
  expect((await _quota(coach)).remaining, before.remaining - 1);
  final usageAfter = (await _usage(coach)).total;
  expect(usageAfter.calls, usageBefore.calls + 1);
  expect(usageAfter.generated, usageBefore.generated + 1);
  expect(usageAfter.fallback, usageBefore.fallback);
  return created;
}

Future<void> checkQuotaFallback(
  SupabaseClient coach,
  SupabaseClient otherTrainer,
  SupabaseClient member,
  String id,
  String previousNote,
) async {
  final review = AiReviewRepository(coach);
  final notes = MemberNoteRepository(coach);
  final before = await _quota(coach);
  expect(before.remaining, greaterThan(0));
  expect((await _quota(otherTrainer)).remaining, before.remaining);
  await expectLater(
    member.rpc('ai_quota_status'),
    throwsA(isA<PostgrestException>()),
  );
  final prior = (await _usage(coach)).total;
  expect((await _usage(otherTrainer)).total.calls, 0);
  await expectLater(
    member.rpc('center_ai_usage'),
    throwsA(isA<PostgrestException>()),
  );
  // 격식체만 모델 대역이 429를 반환한다. 이후 다른 기능은 모델에 닿지 않아야 한다.
  final message = await review.generateMessageDraft(
    memberId: id,
    triggerType: 'manual',
    tone: '격식 있게',
  );
  expect(message.content, contains('문의 사항이 있으시면'));
  expect((await _quota(otherTrainer)).remaining, 0);
  final pitch = await review.generateRenewalPitch(memberId: id);
  final guide = await review.generateCoachingDraft(memberId: id);
  expect(pitch.content, contains('앞으로의 운동 계획'));
  expect(guide.content, contains('천천히 연습'));
  final pending = await review.listPendingMessages();
  for (final result in [message, pitch, guide]) {
    expect(result.fallback, isTrue);
    final draft = pending.singleWhere((draft) => draft.id == result.draftId);
    expect(draft.status, NotificationStatus.draft);
    expect(draft.aiGenerated, isFalse);
    expect(
      await member
          .from('outgoing_notifications')
          .select('id')
          .eq('id', result.draftId),
      isEmpty,
    );
  }
  final reused = await review.generateCoachingDraft(memberId: id);
  expect(reused.reused && reused.fallback, isTrue);
  expect(reused.draftId, guide.draftId);
  await notes.delete(previousNote);
  final memo = await coach.functions.invoke(
    'web-memo-check',
    body: {'memberId': id},
  );
  final note = (await notes.listForMember(
    id,
  )).singleWhere((n) => n.id == memo.data['noteId']);
  expect(note.isTemplate && note.isDraft, isTrue);
  expect(note.content, contains('다시 연습해 보고 싶은'));
  expect(await member.from('member_notes').select('id'), isEmpty);
  final again = await coach.functions.invoke(
    'web-memo-check',
    body: {'memberId': id},
  );
  expect(again.data['reused'], isTrue);
  expect(again.data['noteId'], note.id);
  for (final result in [message, pitch, guide]) {
    await review.cancel(result.draftId);
  }
  // 429 한 번과 내부에서 대체된 세 번을 구분한다. 취소와 재사용은 수치를 바꾸지 않는다.
  final usage = await _usage(coach);
  expect(usage.total.calls, prior.calls + 1);
  expect(usage.total.generated, prior.generated);
  expect(usage.total.fallback, prior.fallback + 4);
  expect(usage.total.provider, 1);
  expect(usage.total.daily, 3);
  for (final kind in AiFeature.values) {
    expect(usage.features[kind]!.fallback, 1);
    expect(usage.features[kind]!.generated, greaterThan(0));
  }
  expect((await _usage(otherTrainer)).total.drafts, 0);
}
