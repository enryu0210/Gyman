import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:gyman/domain/booking_hours.dart';
import 'package:gyman/domain/models/body_measurement.dart';
import 'package:gyman/domain/models/class_video.dart';
import 'package:gyman/domain/models/enums.dart';
import 'package:gyman/domain/models/member.dart';
import 'package:gyman/domain/models/member_condition.dart';
import 'package:gyman/domain/models/pt_contract.dart';
import 'package:gyman/domain/models/self_workout_log.dart';
import 'package:gyman/features/trainer/booking/working_hours_repository.dart';
import 'package:gyman/features/trainer/member/health_permission.dart';
import 'package:gyman/features/trainer/member/member_providers.dart';
import 'package:gyman/features/trainer/contract/contract_providers.dart';
import 'package:gyman/features/trainer/contract/contract_repository.dart';
import 'package:gyman/features/trainer/member_card/body_measurement_providers.dart';
import 'package:gyman/features/trainer/member_card/member_note_providers.dart';
import 'package:gyman/features/trainer/member_card/member_note_repository.dart';
import 'package:gyman/features/trainer/member_card/class_video_providers.dart';
import 'package:gyman/features/trainer/member_card/member_condition_providers.dart';
import 'package:gyman/features/trainer/renewal/renewal_alert_providers.dart';
import 'package:gyman/features/trainer/renewal/renewal_alert_repository.dart';
import 'package:gyman/features/trainer/ai_review/ai_review_providers.dart';
import 'package:gyman/features/trainer/ai_review/ai_review_repository.dart';
import 'package:gyman/features/trainer/chat/trainer_chat_providers.dart';
import 'package:gyman/features/trainer/chat/trainer_chat_repository.dart';
import 'package:gyman/features/self_log/self_log_providers.dart';

// 이번 갤러리의 예약과 운동 기록은 같은 주간을 가리켜야 한다.
final galleryNow = DateTime(2026, 12, 23, 15, 30);

// 공개한 설명만 회원용 화면의 근거로 사용한다.
MemberCondition sharedCondition(String memberId) => MemberCondition(
  id: 'pose',
  memberId: memberId,
  code: ConditionCatalog.customCode,
  label: '스쿼트 좌우 균형',
  source: ConditionSource.trainerObservation,
  memberNote: '다음 수업에서 정면 영상을 보며 양발에 체중이 고르게 실리는지 함께 확인해요.',
  createdAt: galleryNow,
  updatedAt: galleryNow,
);

// 첫 등록 여부에만 관여한다. 캡처 중 근무표를 저장하려 하면 테스트가 실패해야 한다.
class EmptyHours extends Fake implements WorkingHoursRepository {
  @override
  Future<List<WorkingHours?>?> loadWeek() async => null;
}

// 앱에 가입한 회원과 아직 초대 전인 회원을 함께 두어 같은 목록에서 두 상태를 확인한다.
final people = [
  for (final (i, name) in ['이서윤', '정유진', '서지호', '김다은', '윤도현', '박민우'].indexed)
    Member(
      id: i == 0 ? 'member' : name,
      name: name,
      createdAt: DateTime(2026, 11, 2 + i),
      userId: i == 4 ? null : 'user-$i',
      inviteCode: i == 4 ? 'DEMO26' : null,
      goal: ['하체 근력 향상', '체력 향상', '자세 개선', '러닝 보강', '규칙적인 운동', '기초 근력'][i],
      experience: '웨이트 트레이닝 6개월',
      aiConsent: i == 0,
      offlineConsentConfirmedAt: DateTime(2026, 11, 2 + i),
    ),
];

final measurements = [
  for (var i = 0; i < 4; i++)
    BodyMeasurement(
      id: 'measure-$i',
      memberId: 'member',
      measuredAt: DateTime(2026, 12, galleryNow.day - 1 - i * 7),
      createdAt: galleryNow,
      // 실제 측정 입력처럼 소수점 첫째 자리까지의 값만 사용한다.
      weightKg: (624 + i * 2) / 10,
      bodyFatPct: (235 + i * 4) / 10,
      skeletalMuscleKg: (256 - i * 2) / 10,
    ),
];

final videos = [
  for (final (i, title) in ['백 스쿼트 · 측면', '런지 · 정면'].indexed)
    ClassVideo(
      id: 'clip-$i',
      memberId: 'member',
      storagePath: 'demo/clip-$i',
      title: title,
      createdAt: DateTime(2026, 12, 10 - i * 3, 16),
      durationSec: 28 + i * 7,
      sizeBytes: 4200000,
    ),
];

final workouts = [
  for (final (i, workout) in [
    '상체 운동 · 랫 풀다운 3세트',
    '러닝 25분과 스트레칭',
    '하체 운동 · 스쿼트 3세트',
  ].indexed)
    SelfWorkoutLog(
      id: 'log-$i',
      memberId: 'member',
      loggedAt: DateTime(2026, 12, galleryNow.day - 1 - i, 18),
      createdAt: galleryNow,
      workout: workout,
      conditionScore: 8 - i,
      note: i == 0 ? '지난주보다 자세가 안정적으로 느껴졌어요.' : null,
    ),
];

final drafts = [
  for (final (i, trigger) in [
    'coaching_guide',
    'renewal_five_left',
    'pre_session',
  ].indexed)
    MessageDraft(
      id: 'draft-$i',
      memberId: people[i].id,
      memberName: people[i].name,
      triggerType: trigger,
      content: [
        '서윤님, 이번 수업에서 확인한 스쿼트 자세를 영상으로 남겼어요. 다음 수업에서 지난 기록과 함께 비교해 봐요.',
        '유진님, PT가 5회 남았어요. 이번 주에 지난 운동 기록을 돌아보고 다음 달 목표를 함께 정해볼까요?',
        '지호님, 내일 오전 10시 수업 때 뵙겠습니다.',
      ][i],
      status: i == 2 ? NotificationStatus.approved : NotificationStatus.draft,
      aiGenerated: i != 2,
      scheduledFor: DateTime(2026, 12, galleryNow.day, 19),
      createdAt: galleryNow,
    ),
];

List<Override> trainerData({bool healthAllowed = true}) => [
  healthPermissionProvider.overrideWith((_, id) async => healthAllowed),
  daysOffProvider.overrideWith(
    (_) async => [DateTime(2026, 12, 25), DateTime(2027, 1, 1)],
  ),
  membersListProvider.overrideWith((_) async => people),
  memberByIdProvider.overrideWith(
    (_, id) async => people.firstWhere((p) => p.id == id),
  ),
  trainerRenewalAlertsProvider.overrideWith(
    (_) async => [
      for (final (i, level) in [
        RenewalAlertLevel.fiveLeft,
        RenewalAlertLevel.expiring,
      ].indexed)
        RenewalAlertItem(
          contractId: 'alert-$i',
          memberId: people[i + 1].id,
          memberName: people[i + 1].name,
          totalSessions: 20,
          usedSessions: 15 + i * 3,
          remainingSessions: 5 - i * 3,
          startDate: DateTime(2026, 10),
          endDate: DateTime(2026, 12, 31 - i * 12),
          level: level,
        ),
    ],
  ),
  contractsForMemberProvider.overrideWith(
    (_, id) async => [
      PtContract(
        id: 'contract',
        memberId: id,
        trainerId: 'sample',
        totalSessions: 10,
        startDate: DateTime(2026, 12),
        endDate: DateTime(2027, 2),
        price: 600000,
        createdAt: galleryNow,
      ),
    ],
  ),
  contractStatusForMemberProvider.overrideWith(
    (_, id) async => [
      ContractStatusRow(
        contractId: 'contract',
        memberId: id,
        trainerId: 'sample',
        totalSessions: 10,
        usedSessions: 2,
        remainingSessions: 8,
        startDate: DateTime(2026, 12),
        endDate: DateTime(2027, 2),
      ),
    ],
  ),
  conditionsForMemberProvider.overrideWith(
    (_, id) async => [sharedCondition(id)],
  ),
  pendingMessagesProvider.overrideWith((_) async => drafts),
  notesForMemberProvider.overrideWith(
    (_, id) async => [
      MemberNote(
        id: 'ai',
        memberId: id,
        source: NoteSource.aiDraft,
        content:
            '• 진행 종목 · 백 스쿼트\n• 컨디션은 good 상태로 확인됨.\n• 다음 확인 질문 · 마지막 세트는 어땠나요?',
        createdAt: galleryNow,
        sourceSessionId: 'lesson',
        confirmedAt: null,
      ),
      MemberNote(
        id: 'memo',
        memberId: id,
        source: NoteSource.manual,
        content: '다음 시간에는 스쿼트 측면 영상을 먼저 확인하고 지난 세트와 비교하기.',
        createdAt: galleryNow,
        sourceSessionId: null,
        confirmedAt: null,
      ),
    ],
  ),
  measurementsForMemberProvider.overrideWith((_, _) async => measurements),
  videosForMemberProvider.overrideWith((_, _) async => videos),
  selfLogsForMemberProvider.overrideWith((_, _) async => workouts),
  trainerConversationsProvider.overrideWith(
    (_) async => [
      for (final (i, text) in [
        '오늘 4시에 뵐게요!',
        '다음 주에도 같은 시간 괜찮을까요?',
        '운동 기록 확인했습니다.',
        '내일 수업 신청했어요.',
      ].indexed)
        TrainerConversation(
          peerUserId: 'user-$i',
          memberId: people[i].id,
          memberName: people[i].name,
          lastMessage: text,
          lastAt: galleryNow.subtract(Duration(minutes: 15 + i * 42)),
          unreadCount: i < 2 ? 2 - i : 0,
        ),
    ],
  ),
];
