import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:gyman/core/config/env.dart';
import 'package:gyman/domain/booking_hours.dart';
import 'package:gyman/domain/models/body_assessment.dart';
import 'package:gyman/features/admin/handover/handover_repository.dart';
import 'package:gyman/features/body_photos/photo_repository.dart';
import 'package:gyman/features/member/booking/member_booking_repository.dart';
import 'package:gyman/features/trainer/contract/contract_repository.dart';
import 'package:gyman/features/trainer/member/member_repository.dart';
import 'package:gyman/features/trainer/session_log/session_repository.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'center_media_web_check.dart';

// 겸직 관리자의 센터 조회 권한이 개인 수업 목록에 섞이지 않는지도 확인한다.
Future<void> checkHandover({
  required SupabaseClient coach,
  required SupabaseClient successor,
  required SupabaseClient member,
  required String profileId,
}) async {
  final previousId = coach.auth.currentUser!.id;
  final nextId = successor.auth.currentUser!.id;
  final account = member.auth.currentUser!.id;
  final previous = Env.centerWeb ? await LiveChatCheck.open(coach) : null;
  final next = Env.centerWeb ? await LiveChatCheck.open(successor) : null;
  final chatFile = '$account/prior.jpg';
  // 격리 시험도 실제 촬영과 같은 회차 경로와 별도 동의 절차를 거친다.
  final photos = PhotoRepository(coach);
  final mine = PhotoRepository(member);
  final bytes = Uint8List.fromList([255, 216, 255, 217]);
  const jpeg = FileOptions(contentType: 'image/jpeg');
  await member.from('self_workout_logs').insert({'workout': '이전 개인 운동'});
  await coach.from('member_notes').insert({
    'trainer_id': previousId,
    'member_id': profileId,
    'content': '개인 메모',
  });
  Future<String> savePhoto() =>
      photos.save(profileId, BodyPhotoView.front, DateTime.now(), bytes);
  final album = (await mine.album(null))!;
  expect(album.consent, isFalse);
  await expectLater(savePhoto(), throwsA(isA<StorageException>()));
  await mine.consent(album);
  final assessmentId = await savePhoto();
  final photo = BodyAssessment.photoPath(
    memberId: profileId,
    assessmentId: assessmentId,
    view: BodyPhotoView.front,
  );
  await member.storage
      .from('chat-images')
      .uploadBinary(chatFile, bytes, fileOptions: jpeg);
  await member.from('messages').insert({
    'sender_id': account,
    'receiver_id': previousId,
    'image_path': chatFile,
  });
  await previous?.expectOnly(previousId);
  expect(await coach.storage.from('chat-images').download(chatFile), bytes);
  expect(await coach.storage.from('body-photos').download(photo), bytes);
  // 파일 경로를 아는 회원에게도 검수 전 분석과 원본은 공개하지 않는다.
  expect(
    await member.from('body_assessments').select().eq('id', assessmentId),
    isEmpty,
  );
  await expectLater(
    member.storage.from('body-photos').download(photo),
    throwsA(isA<StorageException>()),
  );
  await coach
      .from('body_assessments')
      .update({'trainer_comment': '확인했습니다.'})
      .eq('id', assessmentId);
  expect(
    await member.from('body_assessments').select().eq('id', assessmentId),
    hasLength(1),
  );
  expect(await member.storage.from('body-photos').download(photo), bytes);
  expect(
    await coach.from('self_workout_logs').select().eq('member_id', profileId),
    hasLength(1),
  );

  final centerId =
      (await coach
              .from('admin_profiles')
              .select('center_id')
              .eq('user_id', coach.auth.currentUser!.id)
              .single())['center_id']
          as String;
  final admin = HandoverRepository(coach, previousId, centerId);
  final guest = HandoverRepository(successor, nextId, centerId);
  await expectLater(guest.load(), throwsA(isA<PostgrestException>()));
  final before = await admin.load();
  expect(
    before.trainers.map((t) => t.id),
    unorderedEquals([previousId, nextId]),
  );
  final student = MemberBookingRepository(member);
  final contract = (await student.listBookableContracts()).single;
  final day = DateTime.now().add(const Duration(days: 3));
  final pending = await student.requestBooking(
    contractId: contract.contractId,
    scheduledAt: bookingStart(day, 960),
  );
  final screen = await admin.load();
  final selected = screen.members.singleWhere((m) => m.id == profileId);
  expect(selected.remaining, 9);
  expect(selected.bookings, 1);
  final stale = before.members.singleWhere((m) => m.id == profileId);
  await expectLater(
    admin.transfer(stale, nextId),
    throwsA(isA<HandoverFailure>()),
  );

  // 두 탭에서 동시에 확정해도 실제 변경과 이력은 한 번만 생성돼야 한다.
  Future<bool> confirm() async {
    try {
      await admin.transfer(selected, nextId);
      return true;
    } on HandoverFailure {
      return false;
    }
  }

  expect(
    await Future.wait([confirm(), confirm()]),
    unorderedEquals([true, false]),
  );
  final after = await admin.load();
  expect(after.history.single.remaining, 9);
  expect(after.members.singleWhere((m) => m.id == profileId).trainerId, nextId);
  expect(await MemberRepository(coach).findById(profileId), isNull);
  expect(await MemberRepository(successor).findById(profileId), isNotNull);
  expect(await ContractRepository(coach).listForMember(profileId), isEmpty);
  expect(
    (await ContractRepository(
      successor,
    ).listStatusForMember(profileId)).single.remainingSessions,
    9,
  );
  expect(
    await SessionRepository(coach).listPendingRequestsForCurrentTrainer(),
    isEmpty,
  );
  final requests = await SessionRepository(
    successor,
  ).listPendingRequestsForCurrentTrainer();
  expect(requests.single.session.id, pending.id);
  final sessions = await SessionRepository(
    successor,
  ).listRecentForMember(profileId);
  expect(
    sessions.singleWhere((s) => s.hasRecord).session.recordedByTrainerId,
    previousId,
  );
  expect(sessions.singleWhere((s) => s.hasRecord).record!.nextMemo, isNull);
  expect(await successor.from('messages').select(), isEmpty);
  expect(await successor.from('member_notes').select(), isEmpty);
  expect(await successor.from('self_workout_logs').select(), isEmpty);
  // 목록뿐 아니라 알려진 경로로 파일을 요청하더라도 이전 자료가 열리지 않아야 한다.
  await expectLater(
    successor.storage.from('chat-images').download(chatFile),
    throwsA(isA<StorageException>()),
  );
  await expectLater(
    successor.storage.from('body-photos').download(photo),
    throwsA(isA<StorageException>()),
  );
  expect(await member.storage.from('body-photos').download(photo), bytes);
  expect(await member.from('self_workout_logs').select(), hasLength(1));
  await member.from('self_workout_logs').insert({'workout': '인계 후 운동'});
  expect(
    (await successor.from('self_workout_logs').select()).single['workout'],
    '인계 후 운동',
  );
  await member.from('messages').insert({
    'sender_id': account,
    'receiver_id': nextId,
    'content': '새 대화',
  });
  await next?.expectOnly(nextId);
  await previous?.expectOnly(previousId);
  expect((await successor.from('messages').select()).single['content'], '새 대화');
  expect((await student.listBookableContracts()).single.remainingSessions, 9);
  expect(
    (await student.availability(
      contractId: contract.contractId,
      day: day,
    )).configured,
    isFalse,
  );
  await student.cancelRequest(pending.id);

  // 이전 계정으로 재인계해도 계약·수업을 복제하지 않는다. 이어지는 탈퇴 검증에서도 재확인한다.
  final revised = (await admin.load()).members.singleWhere(
    (m) => m.id == profileId,
  );
  await admin.transfer(revised, previousId);
  expect((await admin.load()).history, hasLength(2));
  expect(await MemberRepository(successor).findById(profileId), isNull);
  expect(
    (await student.listBookableContracts()).single.contractId,
    contract.contractId,
  );
}
