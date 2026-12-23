import 'package:flutter_test/flutter_test.dart';
import 'package:gyman/domain/models/member_condition.dart';
import 'package:gyman/features/coaching/coaching_repository.dart';
import 'package:gyman/features/trainer/member_card/member_condition_repository.dart';
import 'package:gyman/features/trainer/member_card/member_note_repository.dart';
import 'package:gyman/features/trainer/session_log/session_repository.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// 화면에 메모를 그리지 않는 것과 서버가 직접 요청까지 막는 것을 구분해 확인한다.
Future<void> checkConditionNotes({
  required SupabaseClient coach,
  required SupabaseClient member,
  required SupabaseClient otherMember,
  required SupabaseClient otherTrainer,
  required String memberId,
}) async {
  final trainer = MemberConditionRepository(coach);
  final mine = MyConditionRepository(member);
  final today = DateTime.now();
  final id = await trainer.add(
    recordedBy: coach.auth.currentUser!.id,
    condition: MemberCondition(
      id: '',
      memberId: memberId,
      code: 'custom',
      label: '동작 준비',
      source: ConditionSource.trainerObservation,
      memberNote: '  같이 연습한 준비 동작을 기억해 주세요.  ',
      trainerNote: '비공개 관찰',
      createdAt: today,
      updatedAt: today,
    ),
  );
  final shared = (await mine.listMine()).single;
  expect(shared.sharedDescription, '같이 연습한 준비 동작을 기억해 주세요.');
  expect(shared.trainerNote, isNull);
  expect((await trainer.listForMember(memberId)).single.trainerNote, '비공개 관찰');
  expect(await MyConditionRepository(otherMember).listMine(), isEmpty);
  for (final client in [member, otherMember, otherTrainer]) {
    expect(
      await MemberConditionRepository(client).listForMember(memberId),
      isEmpty,
    );
  }
  await expectLater(
    member.from('member_conditions').select('trainer_note'),
    throwsA(
      isA<PostgrestException>().having((e) => e.code, '전용 메모 접근 차단', '42501'),
    ),
  );
  await trainer.setActive(id: id, active: false);
  expect(await mine.listMine(), isEmpty);
  await trainer.setActive(id: id, active: true);
  expect((await mine.listMine()).single.id, id);

  // 외부 모델만 고정 응답으로 대체한다. 함수의 입력 구성, 결과 저장과 조회는 실제 코드를 사용한다.
  final lesson = (await SessionRepository(
    coach,
  ).listRecentForMember(memberId)).single;
  final notes = MemberNoteRepository(coach);
  const cases = {'normal': '보통', 'bad': '나쁨', 'good': '좋음'};
  for (final entry in cases.entries) {
    await coach
        .from('session_records')
        .update({
          'condition': entry.key,
          'pain': '가상 무릎 통증 010-0000-0000',
          'next_memo': 'private@example.invalid',
        })
        .eq('session_id', lesson.session.id);
    final response = await coach.functions.invoke(
      'web-memo-check',
      body: {'memberId': memberId, 'sessionId': lesson.session.id},
    );
    final expected = '• 컨디션은 ${entry.value} 상태로 확인됨.';
    final content = response.data['content'] as String;
    expect(content, contains(expected));
    expect(content, contains('가상 무릎 통증 010-0000-0000'));
    expect(content, contains('private@example.invalid'));
    expect(content, contains('다음 확인 질문'));
    expect(content, isNot(contains('검수용 추론')));
    final note = (await notes.listForMember(
      memberId,
    )).singleWhere((n) => n.id == response.data['noteId']);
    expect(note.content, content);
    expect(note.isDraft, isTrue);
    expect(await member.from('member_notes').select(), isEmpty);
  }
}
