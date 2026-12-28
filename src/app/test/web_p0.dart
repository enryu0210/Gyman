// Windows의 웹 테스트 경로 구분자 문제를 피하기 위해 최상위 진입점으로 묶는다.
// 기본 테스트 수집 때는 개별 파일이 이미 포함되므로 이 파일은 직접 실행한다.
import 'package:flutter_test/flutter_test.dart';

import 'features/attachment_test.dart' as attachments;
import 'features/class_review_test.dart' as scenes;
import 'domain/class_video_mark_test.dart' as marks;
import 'domain/photo_comparison_test.dart' as photos;
import 'domain/photo_quality_test.dart' as quality;
import 'domain/front_photo_pose_test.dart' as pose;
import 'domain/photo_joints_test.dart' as joints;
import 'features/joint_editor_test.dart' as editor;
import 'features/retention_status_test.dart' as retention;
import 'features/center_ai_usage_test.dart' as usage;
import 'features/ai_quota_test.dart' as quota;
import 'features/ai_guidance_test.dart' as guidance;
import 'features/auth_redirect_test.dart' as redirect;
import 'features/booking_availability_test.dart' as booking;
import 'features/claim_consent_test.dart' as claim;
import 'features/consent_record_test.dart' as consent;
import 'features/handover_test.dart' as handover;
import 'features/pre_session_review_test.dart' as notice;
import 'features/privacy_ui_test.dart' as privacy;
import 'features/sensitive_consent_test.dart' as sensitive;
import 'features/service_operator_test.dart' as support;
import 'features/shared_condition_test.dart' as conditions;
import 'features/trainer_hours_setup_test.dart' as hours;

import 'features/center_admin_invite_test.dart' as center_admin_invite;
import 'features/center_trainers_test.dart' as center_trainers;
import 'features/account_security_test.dart' as security;
import 'features/member_invitation_test.dart' as member_invitation;
import 'features/member_payment_test.dart' as member_payment;
import 'features/monthly_report_test.dart' as monthly_report;
import 'features/operating_profit_test.dart' as operating_profit;
import 'features/receivable_followups_test.dart' as receivable_followups;
import 'features/settlement_appeal_test.dart' as settlement_appeal;
import 'features/settlement_test.dart' as settlement;
import 'features/support_inbox_test.dart' as support_inbox;
import 'features/required_documents_test.dart' as required_documents;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  group('브라우저 첨부',attachments.main);
  group('수업 장면 공개',scenes.main);
  group('시점 피드백',marks.main);
  group('체형 사진 비교', photos.main);
  group('촬영 화질', quality.main);
  group('정면 사진 참고선', pose.main);
  group('관절 보정과 위치 대조', joints.main);
  group('사진 관절 편집기', editor.main);
  group('운영 알림', retention.main);
  group('관리자 초대', center_admin_invite.main);
  group('소속 관리', center_trainers.main);
  group('계정 보안', security.main);
  group('회원 초대 보호', member_invitation.main);
  group('회원 수납', member_payment.main);
  group('월간 리포트', monthly_report.main);
  group('손익', operating_profit.main);
  group('미수금', receivable_followups.main);
  group('이의', settlement_appeal.main);
  group('정산', settlement.main);
  group('문의', support_inbox.main);
  group('약관 변경', required_documents.main);
  group('역할 경로', redirect.main);
  group('운영 권한', support.main);
  group('회원 인수인계', handover.main);
  group('체형 설명과 AI 메모', conditions.main);
  group('전날 안내', notice.main);
  group('센터 AI 사용량', usage.main);
  group('AI 공용 한도와 기본 문구', quota.main);
  group('AI 재등록과 코칭 가이드', guidance.main);
  group('동의 기록', consent.main);
  group('건강정보 동의 설정', sensitive.main);
  group('가입·개인정보', privacy.main);
  group('계정 연결', claim.main);
  group('예약', booking.main);
  group('근무표', hours.main);
}
