import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gyman/features/settings/settings_providers.dart';
import 'package:gyman/features/settings/settings_repository.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show User;
import 'package:gyman/domain/models/center_rules.dart';
import 'package:gyman/domain/models/chat_message.dart';
import 'package:gyman/domain/models/enums.dart';
import 'package:gyman/domain/models/faq_item.dart';
import 'package:gyman/features/admin/center/center_settings_providers.dart';
import 'package:gyman/features/admin/center/center_settings_repository.dart';
import 'package:gyman/features/admin/dashboard/admin_dashboard_providers.dart';
import 'package:gyman/features/admin/dashboard/admin_dashboard_repository.dart';
import 'package:gyman/features/admin/support/support_inbox_providers.dart';
import 'package:gyman/features/admin/support/support_inbox_repository.dart';
import 'package:gyman/features/auth/auth_providers.dart';
import 'package:gyman/features/auth/role_repository.dart';
import 'package:gyman/features/chat/chat_providers.dart';
import 'package:gyman/features/faq/center_faq_providers.dart';
import 'package:gyman/features/member/ai_consent/member_ai_consent_providers.dart';
import 'package:gyman/features/member/ai_consent/member_ai_consent_repository.dart';
import 'package:gyman/features/member/chat/member_chat_providers.dart';
import 'package:gyman/features/member/notices/member_notices_repository.dart';
import 'package:gyman/features/member/videos/member_videos_providers.dart';
import 'package:gyman/features/self_log/self_log_providers.dart';

import '../redesign_samples.dart';
import 'trainer_data.dart';
import 'package:gyman/features/settlements/appeal_repository.dart';

// 초대 코드 화면은 진입 즉시 동의를 기록하므로 캡처에서만 쓰기를 차단한다.
class _NoConsentWrite extends Fake implements SettingsRepository {
  @override
  Future<void> recordConsent({bool? sensitiveAgreed}) async {}
}

// 가입·복구 화면은 인증 상태만 바꾼다. 실제 인증 요청과 알림 전송은 하지 않는다.
class _Recovery extends PasswordRecoveryNotifier {
  @override
  bool build() => true;
}

List<Override> accessDefaults({bool recovery = false}) => [
  settingsRepositoryProvider.overrideWithValue(_NoConsentWrite()),
  isSupabaseReadyProvider.overrideWithValue(true),
  passwordRecoveryProvider.overrideWith(recovery ? _Recovery.new : _Normal.new),
];

List<Override> accessData({bool signedIn = false, bool recovery = false}) => [
  ...accessDefaults(recovery: recovery),
  authStateProvider.overrideWith(
    (_) => Stream.value(
      signedIn
          ? const User(
              id: 'visitor',
              appMetadata: {},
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

List<Override> memberData() => [
  ...samples(
    // 회원의 변화 그래프는 시간순, 트레이너 회원 카드는 최신순이다.
    measurements: measurements.reversed.toList(),
    notices: [
      for (final (i, trigger) in ['coaching_guide', 'pre_session'].indexed)
        MemberNotice(
          id: 'notice-$i',
          triggerType: trigger,
          content: i == 0 ? drafts.first.content : '서윤님, 내일 오후 4시 수업 때 뵙겠습니다.',
          sentAt: DateTime(2026, 12, 15, 18 - i),
          readAt: i == 0 ? null : sampleNow,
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
          sentAt: sampleNow.subtract(Duration(minutes: 25 - i * 5)),
          readAt: sampleNow,
        ),
    ]),
  ),
];

List<Override> adminData({AppealRepository? appeals}) => [
  ...samples(role: UserRole.admin, isAdmin: true),
  if (appeals == null)
    pendingAppealCountProvider.overrideWith((_) async => 0)
  else
    appealRepositoryProvider.overrideWithValue(appeals),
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
          endDate: DateTime(2026, 12, 18 + i * 10),
          price: 1200000,
          doneCount: 18 - i * 3 - (i == 2 ? 1 : 0),
          noShowCount: i == 2 ? 1 : 0,
        ),
    ], sampleNow),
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
          role: 'member',
          message: message,
          appVersion: '1.0.0',
          status: i == 2 ? 'handled' : 'open',
          createdAt: sampleNow.subtract(Duration(hours: 1 + i)),
          handledAt: i == 2 ? sampleNow : null,
        ),
    ],
  ),
];
