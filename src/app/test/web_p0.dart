// Windows의 웹 테스트 경로 구분자 문제를 피하기 위해 최상위 진입점으로 묶는다.
// 기본 테스트 수집 때는 개별 파일이 이미 포함되므로 이 파일은 직접 실행한다.
import 'package:flutter_test/flutter_test.dart';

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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  group('역할 경로', redirect.main);
  group('운영 권한', support.main);
  group('회원 인수인계', handover.main);
  group('체형 설명과 AI 메모', conditions.main);
  group('전날 안내', notice.main);
  group('AI 재등록과 코칭 가이드', guidance.main);
  group('동의 기록', consent.main);
  group('건강정보 동의 설정', sensitive.main);
  group('가입·개인정보', privacy.main);
  group('계정 연결', claim.main);
  group('예약', booking.main);
  group('근무표', hours.main);
}
