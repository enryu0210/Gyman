import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gyman/features/operator/operator_providers.dart';
import 'package:gyman/domain/models/enums.dart';

import '../redesign_samples.dart';
import '../review_test_support.dart';
import 'capture.dart';
import 'role_data.dart';
import 'roster_data.dart';
import 'handover_data.dart';
import 'settlement_data.dart';
import 'appeal_data.dart';
import 'monthly_report_data.dart';
import 'payment_data.dart';
import 'package:gyman/features/admin/settlements/settlement_cards.dart';
import 'package:gyman/features/admin/handover/handover_providers.dart';
import 'package:gyman/features/admin/handover/handover_repository.dart';
import 'operator_data.dart';
import 'invitation_data.dart';
import 'trainer_data.dart';
import 'updates.dart';

// 일반 테스트 때마다 대용량 PNG를 쓰지 않도록 이 파일을 직접 지정할 때만 실행한다.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadReviewFonts);
  captureUpdates();

  testWidgets('계정 · 로그인과 가입 동의', (tester) async {
    final app = Capture(tester, '01-access');
    await app.open(accessData());
    await app.shot('01-login');
    await app.tap('초대 코드로 회원가입');
    await app.shot('02-signup');
  });
  testWidgets('계정 · 개정 문서 확인', (tester) async {
    final app = Capture(tester, '01-access');
    await app.open(accessData(signedIn: true, currentDocs: false));
    expect(find.text('필수 문서를 확인해 주세요'), findsOneWidget);
    await app.shot('07-reconsent');
  });
  testWidgets('계정 · 회원 초대 코드', (tester) async {
    final app = Capture(tester, '01-access');
    await app.open(accessData(signedIn: true));
    await app.shot('03-invitation');
  });
  testWidgets('계정 · 비밀번호 복구', (tester) async {
    final app = Capture(tester, '01-access');
    await app.open(accessData(signedIn: true, recovery: true));
    await app.shot('04-password');
  });
  testWidgets('계정 · 약관과 정책', (tester) async {
    final app = Capture(tester, '01-access');
    await app.open(accessData());
    await app.route('/legal/terms');
    await app.shot('05-terms');
    await app.back();
    await app.route('/legal/privacy');
    await app.shot('06-privacy');
  });

  void trainer(
    String title,
    Future<void> Function(Capture) steps, {
    bool first = false,
  }) {
    testWidgets('트레이너 · $title', (tester) async {
      final app = Capture(tester, '02-trainer');
      await app.open([
        ...samples(
          role: UserRole.trainer,
          clock: galleryNow,
          isAdmin: true,
          pendingReviews: 2,
          hours: first ? EmptyHours() : null,
        ),
        ...trainerData(),
      ]);
      await steps(app);
    });
  }

  testWidgets('개인 정산 · 내역과 이의 접수 및 답변', (tester) async {
    final app = Capture(tester, '10-appeals');
    final repo = SampleAppeals();
    await app.open(personalData(repo));
    await app.route('/settings');
    await app.shot('01-settings');
    await app.tap('내 정산 내역');
    await app.shot('02-statement');
    await tester.tap(find.text('이의 제기').first);
    await app.settle();
    await tester.enterText(find.byType(TextField), sampleReason);
    await app.shot('03-submit');
    await app.tap('이의 접수');
    await app.tap('이의 내역 1');
    await tester.pump(const Duration(seconds: 5));
    await app.shot('04-waiting');
    repo.reply = sampleAnswer;
    await tester.tap(find.byTooltip('정산 새로고침'));
    await app.shot('05-answered');
  });
  testWidgets('개인 정산 · 센터 이의 검토와 답변', (tester) async {
    final app = Capture(tester, '10-appeals');
    final repo = SampleAppeals()
      ..reason = sampleReason
      ..itemIndex = 0;
    await app.open(inboxData(repo));
    await app.shot('06-dashboard');
    await app.tap('정산 이의 제기함');
    await app.shot('07-inbox');
    await app.tap('답변 작성');
    await tester.enterText(find.byType(TextField), sampleAnswer);
    await app.shot('08-answer');
    await app.tap('답변 등록');
    await app.tap('답변 완료 1');
    await tester.pump(const Duration(seconds: 5));
    await app.shot('09-complete');
  });

  testWidgets('미수금 회수와 연락 관리', (tester) async {
    final app = Capture(tester, '14-recovery');
    await app.open(paymentData(SamplePayments()..seedContacts()));
    await app.tap('미수금 회수 관리');
    await app.shot('01-queue');
    await app.tap('약속 경과');
    await app.shot('02-overdue');
    await app.tap('서지안');
    await app.shot('03-member');
    await app.tap('연락 기록 추가');
    await app.tap('납부 약속일  2026-12-15');
    await app.tap('선택');
    await tester.enterText(find.byType(TextField).last, '오늘 저녁까지 입금하기로 함');
    await app.shot('04-record');
    await app.tap('연락 저장');
    await tester.pump(const Duration(seconds: 5));
    await app.tap('이전 연락 2건');
    await app.scrollTo('미수금 연락');
    await app.shot('05-history');
    await app.back();
    await app.back();
    await app.tap('월별 경영 리포트');
    await app.scrollTo('미수금 회수율');
    await app.shot('06-report');
  });

  testWidgets('회원 결제와 미수금 및 환불', (tester) async {
    final app = Capture(tester, '13-payments');
    await app.open(paymentData(SamplePayments()));
    await app.tap('회원 결제 관리');
    await app.shot('01-directory');
    await app.tap('서지안');
    await app.shot('02-member');
    await app.tap('결제 기록');
    await app.tap('계좌이체');
    await tester.enterText(find.byType(TextFormField), '200,000');
    await app.shot('03-installment');
    await app.tap('닫기');
    await app.tap('청구액·예정일');
    await app.shot('04-plan');
    await app.tap('닫기');
    await app.tap('건별 환불');
    await tester.enterText(find.byType(TextFormField), '200,000');
    await app.shot('05-refund');
    await app.tap('환불 기록');
    await tester.pump(const Duration(seconds: 5));
    await app.shot('06-history');
    await app.tap('계약 전체 환불');
    await app.shot('07-full');
    await app.tap('닫기');
    await app.back();
    await app.back();
    await app.tap('월별 경영 리포트');
    await app.scrollTo('계약 매출과 실제 수납');
    await app.shot('08-collections');
  });

  testWidgets('센터 운영비와 월별 손익', (tester) async {
    final app = Capture(tester, '12-operating-profit');
    final repo = SampleReport();
    repo.expenses.seed();
    repo.otherExpenses.seed(preview: true);
    await app.open(monthlyReportData(repo));
    await app.tap('월별 경영 리포트');
    await app.shot('01-summary');
    await app.tap('운영비·손익');
    await app.shot('02-profit');
    await app.tap('운영비 추가');
    await tester.enterText(find.byType(TextFormField).first, '별관 임대료');
    await tester.enterText(find.byType(TextFormField).last, '300,000');
    await app.shot('03-add');
    await app.tap('취소');
    await tester.drag(find.byType(ListView), const Offset(0, -495));
    await app.shot('04-list');
    await tester.tap(find.byTooltip('강현우 수정'));
    await app.shot('05-salary');
    await app.tap('취소');
    await app.tap('엑셀 다운로드');
    await tester.runAsync(() async {
      await File(
        'build/gallery/12-operating-profit/${repo.fileName!}',
      ).writeAsBytes(repo.file!);
    });
    await tester.pump(const Duration(seconds: 5));
    await tester.tap(find.byTooltip('이전 달'));
    await app.settle();
    await app.tap('전월 고정비 가져오기 4건');
    await app.shot('06-copy');
  });

  testWidgets('센터 월별 경영 리포트와 엑셀', (tester) async {
    final app = Capture(tester, '11-monthly-report');
    final repo = SampleReport();
    await app.open(monthlyReportData(repo));
    await app.shot('01-dashboard');
    await app.tap('월별 경영 리포트');
    await app.shot('02-summary');
    await tester.drag(find.byType(ListView), const Offset(0, -620));
    await app.shot('03-members');
    await tester.drag(find.byType(ListView), const Offset(0, 690));
    await app.settle();
    await app.tap('트레이너별');
    await app.shot('04-trainers');
    await app.tap('엑셀 다운로드');
    await tester.runAsync(() async {
      final file = File('build/gallery/11-monthly-report/${repo.fileName!}');
      await file.writeAsBytes(repo.file!);
    });
    await tester.pump(const Duration(seconds: 5));
    repo.incomplete = true;
    await tester.tap(find.byTooltip('리포트 새로고침'));
    await app.shot('05-incomplete');
  });

  trainer('첫 접속', (app) async {
    await app.shot('01-onboarding');
    await app.tap('월요일');
    await app.shot('02-hours');
    await app.tap('다른 요일에 복사');
    await app.shot('03-copy');
  }, first: true);
  trainer('홈과 수업 선택', (app) async {
    await app.shot('04-home');
    await app.tap('회원 선택');
    await app.shot('05-picker');
  });
  trainer('재등록과 바로가기', (app) async {
    await app.scrollTo('재등록 알림');
    await app.shot('04b-renewal');
    await app.tester.tap(find.byTooltip('AI 재등록 멘트').first);
    await app.shot('04c-pitch');
  });
  trainer('시간표와 승인 대기', (app) async {
    await app.route('/trainer/booking', tab: true);
    await app.shot('06-calendar');
    await app.tap('전체 승인 대기 2건');
    await app.shot('07-requests');
    await app.back(sheetItem: '박민우');
    await app.tap('주간 보기');
    await app.shot('08-week');
  });
  trainer('신청 승인과 변경', (app) async {
    await app.route('/trainer/booking', tab: true);
    await app.tap('김다은');
    await app.shot('07b-approval');
  });
  trainer('수업 처리와 차감', (app) async {
    await app.route('/trainer/booking', tab: true);
    await app.tap('정유진');
    await app.shot('08b-status');
  });
  trainer('회원 목록 및 추가', (app) async {
    await app.route('/trainer/members', tab: true);
    await app.shot('09-members');
    await app.tap('회원 추가');
    await app.shot('10-add-member');
  });
  trainer('회원 상세, 계약 및 코칭', (app) async {
    await app.route('/trainer/members', tab: true);
    await app.route('/trainer/members/member');
    await app.shot('11-detail');
    await app.tap('계약 추가');
    await app.shot('12-contract');
    await app.back();
    await app.scrollTo('체형 특이사항');
    await app.shot('13-coaching');
    await app.scrollTo('트레이너 전용 메모');
    await app.shot('14-notes');
    await app.scrollTo('회원 셀프 운동 기록');
    await app.shot('15-history');
  });
  trainer('직전 세트 비교', (app) async {
    await app.route('/trainer/members/member/session/이서윤-${galleryNow.day}-14');
    await app.shot('16-sets');
  });
  trainer('새 수업과 이전 기록 복사', (app) async {
    await app.route('/trainer/members/member/session/new');
    await app.shot('15b-new-log');
    await app.tap('직전 수업 복사');
    await app.shot('15c-copy-record');
  });
  trainer('안내 문구 생성 설정', (app) async {
    await app.route('/trainer/members/member');
    await app.scrollTo('체형 특이사항');
    await app.tester.tap(find.text('AI 초안 생성').first);
    await app.shot('13b-compose');
  });
  trainer('AI 검수와 수정', (app) async {
    await app.route('/trainer/ai-review');
    await app.shot('17-review');
    await app.tap('이서윤');
    await app.shot('18-draft');
  });
  trainer('대화 목록', (app) async {
    await app.route('/trainer/chat', tab: true);
    await app.shot('19-chat');
  });
  trainer('설정과 근무표 변경', (app) async {
    await app.route('/settings');
    await app.shot('20-settings');
    await app.tap('근무 시간');
    await app.shot('21-edit-hours');
  });

  void member(String title, Future<void> Function(Capture) steps) {
    testWidgets('회원 · $title', (tester) async {
      final app = Capture(tester, '03-member');
      await app.open(memberData());
      await steps(app);
    });
  }

  member('홈, 일정과 예약 신청', (app) async {
    await app.shot('01-home');
    await app.route('/member/attendance', tab: true);
    await app.shot('02-attendance');
    await app.route('/member/booking');
    await app.shot('03-bookings');
    await app.tap('새 예약 신청');
    await app.tap('15:50');
    await app.shot('04-request');
  });
  member('운동 기록과 변화 추이', (app) async {
    await app.route('/member/records', tab: true);
    await app.shot('05-records');
    await app.route('/member/records/progress');
    await app.shot('06-progress');
    await app.tap('인바디');
    await app.shot('06b-body');
  });
  member('최근 변화와 바로가기', (app) async {
    await app.scrollTo('바로가기');
    await app.shot('01b-shortcuts');
  });
  member('세트별 상세', (app) async {
    await app.route('/member/records', tab: true);
    await app.tap('백 스쿼트');
    await app.shot('05b-detail');
  });
  member('셀프 운동과 컨디션', (app) async {
    await app.route('/member/self-log');
    await app.shot('07-self-log');
    await app.tap('기록');
    await app.shot('08-condition');
  });
  member('채팅', (app) async {
    await app.route('/member/chat', tab: true);
    await app.shot('09-chat');
  });
  member('내 정보, 안내, 영상과 FAQ', (app) async {
    await app.route('/member/profile', tab: true);
    await app.shot('10-profile');
    await app.route('/member/notices');
    await app.shot('11-notices');
    await app.back();
    await app.route('/member/videos');
    await app.shot('12-videos');
    await app.back();
    await app.route('/member/faq');
    await app.shot('13-faq');
  });
  member('알림, 동의와 문의', (app) async {
    await app.route('/settings');
    await app.shot('14-settings');
    await app.tap('문의하기');
    await app.shot('15-inquiry');
  });
  member('예약 알림 설정', (app) async {
    await app.route('/settings');
    await app.tap('PT 수업 알림');
    await app.shot('14b-reminder');
  });
  testWidgets('센터 관리자 · 매출과 수업 정산', (tester) async {
    final app = Capture(tester, '09-settlement');
    final repo = SampleSettlement();
    await app.open(settlementData(repo));
    await app.shot('01-dashboard');
    await app.tap('매출·수업 정산');
    await app.shot('02-month');
    await tester.tap(find.text('기준 변경').first);
    await app.shot('03-rates');
    await app.tap('취소');
    await app.tap('건별 내역');
    await app.shot('04-items');
    await tester.tap(find.byType(SettlementLine).first);
    await app.shot('05-instructor');
    await app.tap('취소');
    await app.tap('트레이너별');
    await app.tap('월 정산 확정');
    await app.shot('06-close');
    await app.tap('정산 확정');
    await tester.pump(const Duration(seconds: 5));
    await app.shot('07-closed');
    expect(repo.closed, isTrue);
  });

  testWidgets('센터 관리자 · 회원 인수인계와 일정 확인', (tester) async {
    final app = Capture(tester, '08-handover');
    final sample = SampleHandover();
    await app.open([
      ...rosterData(SampleRoster()),
      handoverRepositoryProvider.overrideWithValue(sample),
    ]);
    await app.shot('01-dashboard');
    await app.tap('회원 인수인계');
    await app.shot('02-members');
    await app.back();
    await app.tap('트레이너 관리');
    await app.tap('강현우');
    await app.shot('03-trainer');
    await app.tap('담당 회원 인수인계');
    expect(find.text('박수진 · 2194'), findsNothing);
    await app.shot('04-assigned');
    await app.tap('김도윤 · 6301');
    final selector = find.byType(DropdownButton<HandoverTrainer>);
    await tester.tap(selector);
    await app.settle();
    await app.tap('이서연 · 7635');
    expect(find.textContaining('다른 수업과 겹침'), findsOneWidget);
    await app.shot('05-conflict');
    await tester.tap(selector);
    await app.settle();
    await app.tap('한지우 · 1420');
    await app.shot('06-confirm');
    await app.tap('인수인계 확정');
    expect(sample.transferred, isTrue);
    expect(find.text('김도윤 · 6301'), findsNothing);
    await tester.pump(const Duration(seconds: 5));
    // 탭 내부의 이미 보이는 버튼은 상위 가로 스크롤 위치를 바꾸지 않고 누른다.
    await app.settle();
    await tester.tap(find.text('전체 회원 보기'));
    await app.settle();
    expect(find.text('김도윤 · 6301'), findsOneWidget);
    await app.tap('변경 이력');
    expect(find.text('강현우 → 한지우'), findsOneWidget);
    await app.shot('07-history');
  });
  testWidgets('센터 관리자 · 소속 트레이너와 초대 관리', (tester) async {
    final app = Capture(tester, '07-trainers');
    await app.open(rosterData(SampleRoster()));
    await app.shot('01-dashboard');
    await app.tap('트레이너 관리');
    await app.shot('02-trainers');
    await app.tap('강현우');
    await app.shot('03-detail');
    await app.tap('닫기');
    await app.tap('이서연');
    await app.tap('정보 수정');
    await app.shot('04-edit');
    await app.tap('돌아가기');
    await app.tap('활동 중지');
    await app.shot('05-pause');
    await app.tap('돌아가기');
    await app.tap('닫기');
    await app.tap('트레이너 초대 · 내역');
    await tester.enterText(find.byType(TextField).at(1), '이준호');
    await tester.enterText(find.byType(TextField).last, 'coach@example.test');
    await app.shot('06-issue');
    await app.tap('초대장 만들기');
    await app.shot('07-deliver');
    await app.tap('초대 내역');
    await app.shot('08-pending');
  });
  testWidgets('서비스 운영자 · 센터 등록과 관리자 초대', (tester) async {
    final app = Capture(tester, '06-invitation');
    await app.open([
      ...operatorData(),
      operatorRepositoryProvider.overrideWithValue(
        SampleInvitationRepository(),
      ),
    ]);
    await app.tap('센터 및 구독');
    await app.shot('01-centers');
    await app.tap('센터 등록');
    await tester.enterText(find.byType(TextField).last, '그라운드짐 마포점');
    await app.shot('02-register');
    await app.tap('등록');
    await tester.enterText(find.byType(TextField).at(1), '윤지현');
    await tester.enterText(find.byType(TextField).last, 'studio@example.test');
    await app.shot('03-issue');
    await app.tap('초대장 만들기');
    await app.shot('04-deliver');
    await app.tap('초대 내역');
    await app.shot('05-pending');
  });
  testWidgets('서비스 운영자 · 업무 화면과 미배정 문의', (tester) async {
    final app = Capture(tester, '05-operator');
    await app.open(operatorData());
    await app.shot('01-dashboard');
    await app.tap('센터 및 구독');
    await app.shot('02-centers');
    await app.tap('그라운드짐 성수점');
    await app.shot('03-subscription');
    await app.tap('취소');
    await app.back();
    await app.tap('서비스 장애');
    await app.shot('04-incidents');
    await app.back();
    await app.tap('전체 문의함');
    await app.shot('05-inbox');
    await app.tap('센터 미배정만 보기');
    await app.shot('06-unassigned');
    await app.back();
    await app.tap('탈퇴 사유');
    await app.shot('07-deletions');
  });
  testWidgets('관리자 · 대시보드, 센터 규정과 문의함', (tester) async {
    final app = Capture(tester, '04-admin');
    await app.open(adminData());
    await app.shot('01-dashboard');
    await app.route('/admin/center');
    await app.shot('02-center');
    await app.back();
    await app.route('/admin/support');
    await app.shot('03-inbox');
  });
}
