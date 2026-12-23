import 'package:flutter_test/flutter_test.dart';
import 'package:gyman/domain/models/enums.dart';
import 'package:gyman/features/admin/handover/handover_repository.dart';
import 'package:gyman/features/member/notices/member_notices_repository.dart';
import 'package:gyman/features/trainer/ai_review/ai_review_repository.dart';
import 'package:gyman/features/trainer/contract/contract_repository.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// 격리된 서버에서만 실행한다. AI 중복 확인은 유료 모델 호출 전에 끝나야 한다.
Future<void> checkPreSessionNotices({
  required SupabaseClient coach,
  required SupabaseClient successor,
  required SupabaseClient member,
  required String profileId,
}) async {
  final previousId = coach.auth.currentUser!.id;
  final nextId = successor.auth.currentUser!.id;
  final centerId =
      (await coach
              .from('admin_profiles')
              .select('center_id')
              .eq('user_id', coach.auth.currentUser!.id)
              .single())['center_id']
          as String;
  final admin = HandoverRepository(coach, previousId, centerId);
  final oldReview = AiReviewRepository(coach);
  final newReview = AiReviewRepository(successor);
  final inbox = MemberNoticesRepository(member);
  final contract = (await ContractRepository(
    coach,
  ).listForMember(profileId)).single;
  final korea = DateTime.now().toUtc().add(const Duration(hours: 9));
  final night = DateTime.utc(korea.year, korea.month, korea.day + 1, 23);
  final scheduled = await coach
      .from('sessions')
      .insert({
        'contract_id': contract.id,
        'scheduled_at': night.toIso8601String(),
        'status': 'scheduled',
      })
      .select('id')
      .single();
  final sessionId = scheduled['id'] as String;
  final candidate = await coach.rpc(
    'pre_session_candidate',
    params: {'p_member_id': profileId},
  );
  expect(candidate['id'], sessionId);
  final auto = candidate['already_handled'] == true;
  if (korea.hour >= 9) expect(auto, isTrue);
  await expectLater(
    coach.rpc('enqueue_pre_session_notices'),
    throwsA(isA<PostgrestException>()),
  );

  // 두 요청이 동시에 같은 수업에 저장하려고 해도 한 건만 검수함에 남는다.
  Future<bool> create() async {
    try {
      await coach.from('outgoing_notifications').insert({
        'trainer_id': previousId,
        'target_member_id': profileId,
        'source_session_id': sessionId,
        'trigger_type': 'pre_session',
        'content': '기존 담당자만 쓴 안내',
        'scheduled_for': DateTime.now().toUtc().toIso8601String(),
      });
      return true;
    } on PostgrestException catch (error) {
      if (error.code != '23505') rethrow;
      return false;
    }
  }

  expect(
    await Future.wait([create(), create()]),
    unorderedEquals(auto ? [false, false] : [true, false]),
  );
  final original = (await oldReview.listPendingMessages()).single;
  await oldReview.approve(original.id);
  expect(await inbox.listMyNotices(), isEmpty);
  // 수정 전 승인된 초안을 열어 둔 탭에서도 이전 시각으로 발송할 수 없어야 한다.
  await coach
      .from('sessions')
      .update({
        'scheduled_at': night
            .subtract(const Duration(hours: 1))
            .toIso8601String(),
      })
      .eq('id', sessionId);
  final moved = (await oldReview.listPendingMessages()).single;
  expect(moved.id, isNot(original.id));
  expect(moved.status, NotificationStatus.draft);
  expect(moved.content, contains('22시 00분'));
  await expectLater(
    oldReview.markSent(original.id),
    throwsA(isA<ReviewChanged>()),
  );
  await expectLater(
    oldReview.generateMessageDraft(
      memberId: profileId,
      triggerType: 'pre_session',
      sessionId: sessionId,
    ),
    throwsA(
      isA<AiGenerationException>().having(
        (e) => e.code,
        '중복 안내',
        'notice_exists',
      ),
    ),
  );

  Future<void> transfer(String trainer) async {
    final current = (await admin.load()).members.singleWhere(
      (m) => m.id == profileId,
    );
    await admin.transfer(current, trainer);
  }

  await transfer(nextId);
  expect(await oldReview.listPendingMessages(), isEmpty);
  await expectLater(
    oldReview.markSent(original.id),
    throwsA(isA<ReviewChanged>()),
  );
  final fresh = (await newReview.listPendingMessages()).single;
  expect(fresh.id, isNot(original.id));
  expect(fresh.status, NotificationStatus.draft);
  expect(fresh.displayTime.hour, 20);
  expect(fresh.content, contains('22시 00분'));
  expect(fresh.content, contains('새 담당자 트레이너 드림'));
  expect(fresh.content, isNot(contains('기존 담당자만')));
  expect(await inbox.listMyNotices(), isEmpty);

  // 예전 화면에 있던 한 건이 섞였을 때 다른 회원에게도 일부만 발송되면 안 된다.
  await expectLater(
    newReview.approveAndSendMany([fresh.id, original.id]),
    throwsA(isA<ReviewChanged>()),
  );
  expect(await inbox.listMyNotices(), isEmpty);
  Future<bool> send() async {
    try {
      await newReview.approveAndSend(fresh.id);
      return true;
    } on ReviewChanged {
      return false;
    }
  }

  expect(await Future.wait([send(), send()]), unorderedEquals([true, false]));
  final received = (await inbox.listMyNotices()).single;
  expect(received.content, fresh.content);
  await inbox.markRead(received.id);
  await transfer(previousId);
  expect(await oldReview.listPendingMessages(), isEmpty);
  expect(await newReview.listPendingMessages(), isEmpty);
  expect((await inbox.listMyNotices()).single.readAt, isNotNull);
  final handled = await coach.rpc(
    'pre_session_candidate',
    params: {'p_member_id': profileId},
  );
  expect(handled['already_handled'], isTrue);
}
