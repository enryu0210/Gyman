// 웹 통합 테스트의 두 센터가 같은 브라우저에서 서로의 정보를 읽지 못하는지 확인한다.
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gyman/core/supabase/supabase_client.dart';
import 'package:gyman/domain/models/center_rules.dart';
import 'package:gyman/features/admin/center/center_settings_repository.dart';
import 'package:gyman/features/admin/dashboard/admin_dashboard_providers.dart';
import 'package:gyman/features/admin/support/support_inbox_providers.dart';
import 'package:gyman/features/admin/support/support_inbox_repository.dart';
import 'package:gyman/features/auth/auth_providers.dart';
import 'package:gyman/features/faq/center_faq_repository.dart';
import 'package:gyman/features/settings/settings_repository.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

Future<void> checkCenterAccess({
  required SupabaseClient member,
  required SupabaseClient coach,
  required SupabaseClient other,
  required String message,
}) async {
  final admin = ProviderContainer(
    overrides: [
      supabaseClientProvider.overrideWithValue(coach),
      isSupabaseReadyProvider.overrideWithValue(true),
    ],
  );
  addTearDown(admin.dispose);
  await admin.read(authStateProvider.future);
  final dashboard = await admin.read(adminDashboardProvider.future);
  expect(dashboard.summary.activeContractCount, 2);
  expect(dashboard.summary.activeMemberCount, 2);
  expect(await other.from('v_admin_contract_overview').select(), isEmpty);
  expect(await other.from('account_deletion_logs').select(), isEmpty);

  // 두 센터에 각각 다른 공지를 등록해 회원 화면에 내 센터의 공지만 전달되는지 본다.
  final settings = CenterSettingsRepository(coach);
  final center = await settings.loadSettings();
  await settings.updateRules(
    center.centerId,
    const CenterRules(lateCancelHours: 12),
  );
  expect((await settings.loadSettings()).rules.lateCancelHours, 12);
  await settings.addFaq(question: '취소 기한', answer: '12시간');
  await CenterSettingsRepository(
    other,
  ).addFaq(question: '취소 기한', answer: '24시간');
  final faq = await CenterFaqRepository(member).fetchPolicyFaqs();
  expect(faq.single.answer, '12시간');

  await SettingsRepository(member).submitInquiry(message: message);
  // 배지와 목록을 화면처럼 구독해야 처리 직후 캐시 갱신 누락도 잡을 수 있다.
  admin.listen(openInquiryCountProvider, (_, _) {});
  admin.listen(supportInquiriesProvider, (_, _) {});
  admin.listen(markInquiryHandledControllerProvider, (_, _) {});
  await admin.read(markInquiryHandledControllerProvider.future);
  expect(await admin.read(openInquiryCountProvider.future), 1);
  final ticket = (await admin.read(supportInquiriesProvider.future)).single;
  expect(ticket.message, message);
  final foreign = SupportInboxRepository(other);
  expect(await foreign.fetchAll(), isEmpty);
  await expectLater(
    foreign.markHandled(ticket.id),
    throwsA(isA<PostgrestException>()),
  );
  await admin
      .read(markInquiryHandledControllerProvider.notifier)
      .markHandled(ticket.id);
  expect(admin.read(markInquiryHandledControllerProvider).error, isNull);
  expect(await admin.read(openInquiryCountProvider.future), 0);
  final handled = (await admin.read(supportInquiriesProvider.future)).single;
  expect(handled.handledAt, isNotNull);
}
