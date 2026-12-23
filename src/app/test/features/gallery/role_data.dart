import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show User;

import 'package:gyman/core/config/app_info.dart';
import 'package:gyman/domain/models/center_rules.dart';
import 'package:gyman/domain/models/chat_message.dart';
import 'package:gyman/domain/models/enums.dart';
import 'package:gyman/domain/models/faq_item.dart';
import 'package:gyman/features/admin/center/center_settings_providers.dart';
import 'package:gyman/features/admin/center/center_settings_repository.dart';
import 'package:gyman/features/admin/dashboard/admin_dashboard_providers.dart';
import 'package:gyman/features/admin/dashboard/admin_dashboard_repository.dart';
import 'package:gyman/features/admin/support/deletion_reasons_screen.dart';
import 'package:gyman/features/admin/support/support_inbox_providers.dart';
import 'package:gyman/features/admin/support/support_inbox_repository.dart';
import 'package:gyman/features/auth/auth_providers.dart';
import 'package:gyman/features/auth/role_repository.dart';
import 'package:gyman/features/chat/chat_providers.dart';
import 'package:gyman/features/coaching/coaching_providers.dart';
import 'package:gyman/features/faq/center_faq_providers.dart';
import 'package:gyman/features/member/ai_consent/member_ai_consent_providers.dart';
import 'package:gyman/features/member/ai_consent/member_ai_consent_repository.dart';
import 'package:gyman/features/member/chat/member_chat_providers.dart';
import 'package:gyman/features/member/notices/member_notices_repository.dart';
import 'package:gyman/features/member/videos/member_videos_providers.dart';
import 'package:gyman/features/self_log/self_log_providers.dart';
import 'package:gyman/features/settings/sensitive_consent.dart';
import 'package:gyman/features/settings/settings_providers.dart';
import 'package:gyman/features/settings/settings_repository.dart';

import '../redesign_samples.dart';
import 'trainer_data.dart';

// 초대 코드를 촬영하는 동안에는 동의가 실제로 저장되지 않게 한다.
class _NoConsentWrite extends Fake implements SettingsRepository {
  @override
  Future<void> recordConsent({bool? sensitiveAgreed}) async {}
}

// 가입·복구 화면은 인증 상태만 바꾼다. 실제 인증 요청과 알림 전송은 하지 않는다.
class _Recovery extends PasswordRecoveryNotifier {
  @override
  bool build() => true;
}

List<Override> accessData({bool signedIn = false, bool recovery = false}) => [
  settingsRepositoryProvider.overrideWithValue(_NoConsentWrite()),
  isSupabaseReadyProvider.overrideWithValue(true),
  passwordRecoveryProvider.overrideWith(recovery ? _Recovery.new : _Normal.new),
  authStateProvider.overrideWith(
    (_) => Stream.value(
      signedIn
          ? const User(
              id: 'visitor',
              appMetadata: {'provider': 'email'},
              userMetadata: {},
              aud: 'test',
              createdAt: '2026-12-16',
            )
          : null,
    ),
  ),
  currentRoleInfoProvider.overrideWith(
    (_) async => UserRoleInfo(
      role: null,
      isAdmin: false,
      resolvedForUserId: signedIn ? 'visitor' : null,
    ),
  ),
];

class _Normal extends PasswordRecoveryNotifier {
  @override
  bool build() => false;
}

const faq = FaqItem(
  category: FaqCategory.ptPolicy,
  question: '수업 시간을 바꾸려면 어떻게 하나요?',
  answer: '수업 24시간 전까지 담당 트레이너에게 채팅으로 변경을 요청해 주세요.',
);

List<Override> memberData({bool withdrawn = false}) => [
  mySensitiveConsentProvider.overrideWith(
    (_) async => SensitiveConsent(
      userId: 'sample',
      revision: withdrawn ? 1 : 0,
      agreedAt: withdrawn ? null : DateTime(2026, 12, 1),
      version: withdrawn ? null : kSensitiveConsentVersion,
      withdrawnAt: withdrawn ? galleryNow : null,
    ),
  ),
  myConditionsProvider.overrideWith((_) async => [sharedCondition('member')]),
  ...samples(
    clock: galleryNow,
    // 회원의 변화 그래프는 시간순, 트레이너 회원 카드는 최신순이다.
    measurements: measurements.reversed.toList(),
    notices: [
      for (final (i, trigger) in ['coaching_guide', 'pre_session'].indexed)
        MemberNotice(
          id: 'notice-$i',
          triggerType: trigger,
          content: i == 0 ? drafts.first.content : '서윤님, 내일 오후 4시 수업 때 뵙겠습니다.',
          sentAt: DateTime(2026, 12, galleryNow.day - 1, 18 - i),
          readAt: i == 0 ? null : galleryNow,
        ),
    ],
  ),
  mySelfLogsProvider.overrideWith((_) async => workouts),
  myVideosProvider.overrideWith((_) async => videos),
  myAiConsentProvider.overrideWith(
    (_) async => const MemberAiConsentState(
      trainerRecorded: true,
      memberOptedOut: false,
    ),
  ),
  centerPolicyFaqsProvider.overrideWith((_) async => [faq]),
  myTrainerProvider.overrideWith(
    (_) async => const ChatPeerTrainer(userId: 'coach', name: '한지우'),
  ),
  // 읽음 시각이 있어야 화면을 여는 것만으로 서버에 읽음 처리를 요청하지 않는다.
  chatMessagesProvider.overrideWith(
    (_, key) => Stream.value([
      for (final (i, content) in [
        '오늘 운동 기록도 같이 확인할 수 있을까요?',
        '네, 지난번에 기록한 스쿼트부터 같이 볼게요.',
        '오늘 4시에 뵐게요!',
      ].indexed)
        ChatMessage(
          id: 'chat-$i',
          senderId: i == 1 ? key.$2 : key.$1,
          receiverId: i == 1 ? key.$1 : key.$2,
          content: content,
          sentAt: galleryNow.subtract(Duration(minutes: 25 - i * 5)),
          readAt: galleryNow,
        ),
    ]),
  ),
];

List<Override> adminData({bool operator = false}) => [
  ...samples(
    role: UserRole.admin,
    isAdmin: true,
    isServiceOperator: operator,
    clock: galleryNow,
  ),
  if (operator)
    recentDeletionReasonsProvider.overrideWith(
      (_) async => [
        (
          reason: 'switched',
          detail: '이사로 가까운 센터에 등록했어요.',
          createdAt: galleryNow,
        ),
        (
          reason: 'not_using',
          detail: null,
          createdAt: galleryNow.subtract(const Duration(days: 1)),
        ),
        (
          reason: 'privacy',
          detail: '운동을 쉬는 동안 계정을 정리하려고 합니다.',
          createdAt: galleryNow.subtract(const Duration(days: 3)),
        ),
      ],
    ),
  openInquiryCountProvider.overrideWith((_) async => 2),
  // 표시할 숫자를 화면에 직접 넣지 않고 실제 대시보드 집계 로직을 거친다.
  adminDashboardProvider.overrideWith(
    (_) async => AdminDashboardRepository.aggregate([
      for (final (i, person) in people.indexed)
        AdminContractRow(
          contractId: 'pt-$i',
          memberId: person.id,
          memberName: person.name,
          trainerId: 'trainer-${i % 2}',
          trainerName: i.isEven ? '한지우' : '강현우',
          totalSessions: 20,
          usedSessions: 18 - i * 3,
          remainingSessions: 2 + i * 3,
          startDate: DateTime(2026, 10),
          endDate: DateTime(2026, 12, 26 + i * 10),
          price: 1200000,
          doneCount: 18 - i * 3 - (i == 2 ? 1 : 0),
          noShowCount: i == 2 ? 1 : 0,
        ),
    ], galleryNow),
  ),
  centerSettingsProvider.overrideWith(
    (_) async => CenterSettings(
      centerId: 'studio',
      centerName: '짐앤 PT 스튜디오',
      rules: const CenterRules(lateCancelHours: 24, lateArrivalMinutes: 10),
      faqs: [
        CenterFaq(
          id: 'faq',
          question: faq.question,
          answer: faq.answer,
          sortOrder: 1,
        ),
      ],
    ),
  ),
  supportInquiriesProvider.overrideWith(
    (_) async => [
      for (final (i, message) in [
        '수업 전 알림 시간을 바꾸고 싶어요.',
        '예약 변경은 어디에서 하나요?',
        '지난 수업의 운동 기록은 어떻게 확인할 수 있나요?',
      ].indexed)
        SupportInquiry(
          id: 'inquiry-$i',
          userId: 'member-$i',
          centerId: operator && i == 0 ? null : 'studio',
          role: 'member',
          message: message,
          appVersion: '1.0.0',
          status: i == 2 ? 'handled' : 'open',
          createdAt: galleryNow.subtract(Duration(hours: 1 + i)),
          handledAt: i == 2 ? galleryNow : null,
        ),
    ],
  ),
];
