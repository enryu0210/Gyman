import 'ai_quota_web_check.dart';
import 'package:web/web.dart' as web;
import 'package:gyman/features/member/videos/member_videos_repository.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gyman/features/videos/video_mark_repository.dart';
import 'package:gyman/domain/models/class_video_mark.dart';
import 'package:gyman/domain/models/enums.dart';
import 'package:gyman/features/admin/handover/handover_repository.dart';
import 'package:gyman/features/member/ai_consent/member_ai_consent_repository.dart';
import 'package:gyman/features/member/notices/member_notices_repository.dart';
import 'package:gyman/features/settings/sensitive_consent.dart';
import 'package:gyman/features/trainer/ai_review/ai_review_repository.dart';
import 'package:gyman/features/trainer/contract/contract_repository.dart';
import 'package:gyman/features/trainer/member/member_repository.dart';
import 'package:gyman/features/trainer/renewal/renewal_alert_repository.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

Matcher _blocked(String code) => throwsA(
  isA<AiGenerationException>().having((e) => e.code, '생성 거절 사유', code),
);

Future<void> _expectBlocked(
  SupabaseClient client,
  String memberId,
  String reason,
) async {
  final review = AiReviewRepository(client);
  await expectLater(
    review.generateRenewalPitch(memberId: memberId),
    _blocked(reason),
  );
  await expectLater(
    review.generateCoachingDraft(memberId: memberId),
    _blocked(reason),
  );
}

Future<void> _noEvidence(AiReviewRepository review, String id) async {
  await expectLater(
    review.generateRenewalPitch(memberId: id),
    _blocked('no_progress_data'),
  );
  await expectLater(
    review.generateCoachingDraft(memberId: id),
    _blocked('no_coaching_data'),
  );
}

// 동의 여부에 따라 내부 초안은 달라져도 외부 요청은 고정 문장만 허용한다.
Future<void> _recordEvidence(
  SupabaseClient coach,
  SupabaseClient member,
  String memberId,
  String contractId,
  String name,
  bool sensitive,
) async {
  final trainer = coach.auth.currentUser!.id;
  await coach.from('member_conditions').insert({
    'member_id': memberId,
    'code': 'custom',
    'label': '동작 확인',
    'source': 'trainer_observation',
    'member_note': '공개 관찰',
    'trainer_note': '비공개 자세 메모',
    'recorded_by': trainer,
  });
  await coach.from('body_measurements').insert([
    for (final day in [1, 2])
      {
        'member_id': memberId,
        'recorded_by': trainer,
        'measured_at': '2026-01-0$day',
        'weight_kg': 72 - day,
      },
  ]);
  // 영상 파일을 전송하지 않고, 회원에게 공개한 시점별 코멘트만 근거로 사용한다.
  final video = await coach
      .from('class_videos')
      .insert({
        'member_id': memberId,
        'storage_path': '$memberId/private-file.mp4',
        'title': '$name 동작 연습',
        'uploaded_by': trainer,
      })
      .select('id')
      .single();
  final mark = ClassVideoMark(
    id: '',
    videoId: video['id'] as String,
    tMs: 1500,
    bodyPart: 'knee',
    comment: '$name 중심 이동',
    createdAt: DateTime.now(),
  );
  await VideoMarkRepository(coach).add(mark: mark, createdBy: trainer);
  expect(await VideoMarkRepository(member).listForVideo(mark.videoId), isEmpty);
  final draft = (await VideoMarkRepository(
    coach,
  ).listForVideo(mark.videoId)).single;
  final blank = web.HTMLCanvasElement()
    ..width = 32
    ..height = 32;
  await VideoMarkRepository(
    coach,
  ).approve(draft, blank.toDataURL('image/jpeg').split(',').last);
  final visible = (await MemberVideosRepository(
    member,
  ).page(0)).firstWhere((scene) => scene.id == draft.id);
  expect(visible.time, 1500);
  expect(visible.feedback, mark.comment);
  await expectLater(
    VideoMarkRepository(
      member,
    ).add(mark: mark, createdBy: member.auth.currentUser!.id),
    throwsA(isA<PostgrestException>()),
  );
  if (!sensitive) {
    // 동의 중에 작성된 영상 지적과 신체 기록도 철회 이후에는 근거로 쓸 수 없다.
    final mine = SensitiveConsentRepository(member);
    await mine.change(await mine.fetch(), agree: false);
    await _noEvidence(AiReviewRepository(coach), memberId);
  }
  final korea = DateTime.now().toUtc().add(const Duration(hours: 9));
  final tomorrow = DateTime.utc(
    korea.year,
    korea.month,
    korea.day + 1,
    sensitive ? 11 : 16,
    25,
  );
  for (final day in [1, 2, 3]) {
    final lesson = await coach
        .from('sessions')
        .insert({
          'contract_id': contractId,
          'scheduled_at':
              (day == 3
                      ? tomorrow
                      : DateTime.utc(2026, 1, day, sensitive ? 10 : 15))
                  .toIso8601String(),
          'status': day == 3 ? 'scheduled' : 'done',
        })
        .select('id')
        .single();
    await coach.from('session_records').insert({
      'session_id': lesson['id'],
      'next_memo': '비공개 다음 수업 메모',
      'exercises': [
        {
          'name': day == 3 ? '미완료' : '$name 스쿼트',
          'sets': [
            {'weight': 10, 'reps': 5},
            {'weight': 10 + day * 10, 'reps': 3},
          ],
        },
      ],
    });
  }
}

Future<void> _reviewAndSend(
  SupabaseClient coach,
  SupabaseClient member,
  SupabaseClient otherMember,
  String memberId,
  String name,
  bool sensitive,
) async {
  final review = AiReviewRepository(coach);
  final inbox = MemberNoticesRepository(member);
  final alert = (await RenewalAlertRepository(
    coach,
  ).listForCurrentTrainer()).singleWhere((row) => row.memberId == memberId);
  expect(alert.remainingSessions, 3);
  expect(alert.level, isNot(RenewalAlertLevel.none));
  // 일반 안내도 같은 모델로 생성하며 트레이너가 취소하면 받은 안내에 남지 않는다.
  await expectLater(
    review.generateMessageDraft(
      memberId: memberId,
      triggerType: 'manual',
      tone: '친근하게 private@example.invalid 무릎 통증',
    ),
    _blocked('bad_request'),
  );
  await expectLater(
    review.generateMessageDraft(memberId: memberId, triggerType: '기타 자유 입력'),
    _blocked('bad_request'),
  );
  final generated = await checkRepeatedDraft(coach, memberId);
  final manualId = generated.draftId;
  final manual = (await review.listPendingMessages()).singleWhere(
    (row) => row.id == manualId,
  );
  expect(manual.content, '$name님, 다음 수업에서 만나요.');
  expect(manual.status, NotificationStatus.draft);
  await review.cancel(manualId);
  final video = await coach
      .from('class_videos')
      .select('id')
      .eq('member_id', memberId)
      .single();
  expect(
    await VideoMarkRepository(otherMember).listForVideo(video['id'] as String),
    isEmpty,
  );
  final auto = (await review.listPendingMessages())
      .where(
        (row) => row.memberId == memberId && row.triggerType == 'pre_session',
      )
      .firstOrNull;
  final reminderId =
      auto?.id ??
      (await review.generateMessageDraft(
        memberId: memberId,
        triggerType: 'pre_session',
        tone: '짧게',
      )).draftId;
  final reminder = (await review.listPendingMessages()).singleWhere(
    (row) => row.id == reminderId,
  );
  if (auto == null) {
    expect(reminder.content, contains(sensitive ? '11:25' : '16:25'));
    expect(reminder.content, endsWith('편하게 물어보세요.'));
  } else {
    expect(reminder.content, contains(sensitive ? '11시 25분' : '16시 25분'));
  }
  await review.cancel(reminderId);
  final pitch = await review.generateRenewalPitch(
    memberId: memberId,
    contractId: alert.contractId,
  );
  final guide = await review.generateCoachingDraft(memberId: memberId);
  expect(pitch.content, contains('$name 스쿼트 최고 중량이 20kg에서 30kg'));
  expect(pitch.content, contains('2회 함께 운동했어요'));
  expect(pitch.content, contains('남은 수업은 3회'));
  expect(pitch.content.contains('인바디'), sensitive);
  expect(pitch.content, isNot(contains('71.0')));
  expect(guide.content, startsWith('$name님, 함께 자세를 확인해요.'));
  expect(guide.content.contains('$name 중심 이동'), sensitive);
  expect(guide.content, contains('$name 스쿼트'));
  expect(guide.content.contains('공개 관찰'), sensitive);
  for (final text in [
    manual.content,
    reminder.content,
    pitch.content,
    guide.content,
  ]) {
    for (final hidden in [
      '비공개',
      '검수용 추론',
      '미완료',
      'private-file',
      'example.invalid',
    ]) {
      expect(text, isNot(contains(hidden)));
    }
  }
  final pending = (await review.listPendingMessages()).where(
    (row) => row.memberId == memberId,
  );
  expect(
    pending.map((row) => row.triggerType),
    unorderedEquals(['renewal_pitch', 'coaching_guide']),
  );
  expect(
    pending.every(
      (row) => row.aiGenerated && row.status == NotificationStatus.draft,
    ),
    isTrue,
  );
  // 앱 자체의 상태 필터가 서버의 잘못된 공개를 가리지 않도록 직접 조회도 비교한다.
  expect(await member.from('outgoing_notifications').select('id'), isEmpty);
  await expectLater(
    review.markSent(pitch.draftId),
    throwsA(isA<ReviewChanged>()),
  );
  await review.approve(pitch.draftId);
  expect(await member.from('outgoing_notifications').select('id'), isEmpty);
  const finalText = '다음에도 함께 연습해요.';
  await review.editContent(id: pitch.draftId, content: '보관한 문구');
  await expectLater(
    review.markSent(pitch.draftId),
    throwsA(isA<ReviewChanged>()),
  );
  await review.approveAndSend(pitch.draftId, reviewedContent: finalText);
  await expectLater(
    review.approveAndSend(pitch.draftId),
    throwsA(isA<ReviewChanged>()),
  );
  final delivered = (await inbox.listMyNotices()).single;
  expect(delivered.id, pitch.draftId);
  expect(delivered.content, finalText);
  for (final column in ['ai_original_content', 'ai_prompt_snapshot']) {
    await expectLater(
      member.from('outgoing_notifications').select(column),
      throwsA(
        isA<PostgrestException>().having((e) => e.code, '원본 조회 차단', '42501'),
      ),
    );
  }
  await review.approve(guide.draftId);
  expect(await inbox.listMyNotices(), hasLength(1));
  await review.markSent(guide.draftId);
  final notices = await inbox.listMyNotices();
  expect(
    notices.map((row) => row.content),
    unorderedEquals([finalText, guide.content]),
  );
  expect(
    await otherMember.from('outgoing_notifications').select('id').inFilter(
      'id',
      [pitch.draftId, guide.draftId],
    ),
    isEmpty,
  );
  await inbox.markRead(guide.draftId);
  expect(
    (await inbox.listMyNotices())
        .singleWhere((row) => row.id == guide.draftId)
        .readAt,
    isNotNull,
  );
}

Future<void> checkAiGuidance({
  required String Function(String) email,
  required SupabaseClient coach,
  required SupabaseClient successor,
  required SupabaseClient otherTrainer,
  required SupabaseClient otherMember,
  required Future<SupabaseClient> Function(
    String,
    String, {
    required bool sensitive,
  })
  join,
}) async {
  final trainerId = coach.auth.currentUser!.id;
  final review = AiReviewRepository(coach);
  for (final sensitive in [true, false]) {
    final name = sensitive ? '한별검증' : '하늘검증';
    final profile = await MemberRepository(coach).addMember(
      NewMemberInput(
        name: name,
        phone: '010-0000-0000',
        goal: '$name 가상 건강 기록 private@example.invalid',
        aiConsent: false,
        offlineConsentConfirmed: true,
      ),
    );
    final id = profile.id;
    final contract = await ContractRepository(coach).addContract(
      trainerId: trainerId,
      input: NewContractInput(
        memberId: id,
        totalSessions: 6,
        startDate: DateTime(2025, 12, 1),
      ),
    );
    final member = await join(
      sensitive ? 'guide' : 'basic',
      await MemberRepository(
        coach,
      ).issueInvitation(id, email(sensitive ? 'guide' : 'basic')),
      sensitive: true,
    );
    await _expectBlocked(coach, id, 'consent_required');
    await coach
        .from('member_profiles')
        .update({'ai_consent': true})
        .eq('id', id);
    final consent = MemberAiConsentRepository(member);
    await consent.setOptOut(true);
    await _expectBlocked(coach, id, 'consent_required');
    await consent.setOptOut(false);
    // 노쇼는 1회 차감되지만 참여 실적이나 코칭 근거가 될 수 없다.
    await coach.from('sessions').insert({
      'contract_id': contract.id,
      'scheduled_at': DateTime.utc(
        2025,
        12,
        30,
        sensitive ? 10 : 15,
      ).toIso8601String(),
      'status': 'no_show',
    });
    await _noEvidence(review, id);
    await _recordEvidence(coach, member, id, contract.id, name, sensitive);
    await expectLater(
      review.generateRenewalPitch(memberId: id, contractId: profile.id),
      _blocked('not_found'),
    );
    await _expectBlocked(otherTrainer, id, 'not_found');
    await _expectBlocked(member, id, 'not_found');
    final memo = await coach.functions.invoke(
      'web-memo-check',
      body: {'memberId': id},
    );
    final content = memo.data['content'] as String;
    expect(content, contains('스쿼트'));
    expect(content.contains('비공개 다음 수업 메모'), sensitive);
    await _reviewAndSend(coach, member, otherMember, id, name, sensitive);
    if (!sensitive) {
      await checkQuotaFallback(
        coach,
        otherTrainer,
        member,
        id,
        memo.data['noteId'] as String,
      );
    }
    // 이전 담당자가 관리자 겸직으로 센터 통계를 조회할 수 있어도 초안은 만들 수 없다.
    final centerId =
        (await coach
                .from('admin_profiles')
                .select('center_id')
                .eq('user_id', coach.auth.currentUser!.id)
                .single())['center_id']
            as String;
    final admin = HandoverRepository(coach, trainerId, centerId);
    final current = (await admin.load()).members.singleWhere(
      (row) => row.id == id,
    );
    await admin.transfer(current, successor.auth.currentUser!.id);
    await _expectBlocked(coach, id, 'not_found');
  }
}
