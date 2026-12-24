import 'package:flutter_test/flutter_test.dart';
import 'package:gyman/features/admin/payments/member_payment.dart';
import 'package:gyman/features/admin/payments/payment_repository.dart';
import 'package:gyman/features/admin/reports/report_repository.dart';
import 'package:gyman/features/admin/reports/report_workbook.dart';
import 'package:gyman/features/admin/settlements/settlement_repository.dart';
import 'package:gyman/features/admin/trainers/center_trainer_repository.dart';
import 'package:gyman/features/admin/handover/handover_repository.dart';
import 'package:gyman/features/auth/role_repository.dart';
import 'package:gyman/features/legal/required_documents.dart';
import 'package:gyman/features/operator/operator_repository.dart';
import 'package:gyman/features/trainer/contract/contract_repository.dart';
import 'package:gyman/features/trainer/member/member_repository.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'security_web_check.dart';

// 인증 메일을 보내지 않는 격리 서버에서만 실제 초대를 발급하고 수락한다.
Future<void> checkOperations(
  SupabaseClient operator,
  SupabaseClient other,
  String Function(String) email,
  Future<SupabaseClient> Function(String) create,
) async {
  final ops = OperatorRepository(operator, operator.auth.currentUser!.id);
  // 같은 격리 서버에서 반복 실행해도 이전 센터 이름과 겹치지 않게 한다.
  final center = await ops.addCenter(
    '시범 센터 ${operator.auth.currentUser!.id.substring(0, 8)}',
  );
  expect((await operator.rpc('ai_retention_health'))['checked_at'], isNotNull);
  await expectLater(
    other.rpc('ai_retention_health'),
    throwsA(isA<PostgrestException>()),
  );
  final invite = await ops.issueInvite(center, '센터장', email('manager'));
  final admin = await create('manager');
  final docs = RequiredDocuments(admin);
  final userId = admin.auth.currentUser!.id;
  expect(await docs.current(userId), isFalse);
  await docs.accept(userId);
  expect(await docs.current(userId), isTrue);
  // 수신 주소가 다른 로그인에는 센터 역할이 추가되지 않으며, 수락한 초대는 재사용할 수 없다.
  expect(await RoleRepository(other).acceptStaffInvite(invite.code), isNull);
  expect(await RoleRepository(admin).acceptStaffInvite(invite.code), center);
  await verifyLocalAdmin(admin);
  expect(await RoleRepository(admin).acceptStaffInvite(invite.code), isNull);
  expect(
    (await RoleRepository(admin).getRoleInfo()).isServiceOperator,
    isFalse,
  );
  final scope = (centerId: center, isServiceOperator: false, userId: userId);
  final team = CenterTrainerRepository(admin, userId, center);
  Future<SupabaseClient> joinCoach(String key) async {
    final code = await team.issueInvite(center, '코치$key', email(key));
    final client = await create(key);
    await RequiredDocuments(client).accept(client.auth.currentUser!.id);
    expect(await RoleRepository(client).acceptStaffInvite(code.code), center);
    return client;
  }

  final seller = await joinCoach('seller');
  final coach = await joinCoach('teacher');
  final profile = await MemberRepository(seller).addMember(
    const NewMemberInput(name: '시범 회원', offlineConsentConfirmed: true),
  );
  final now = DateTime.now().toUtc().add(const Duration(hours: 9));
  final month = DateTime(now.year, now.month);
  final contract = await ContractRepository(seller).addContract(
    trainerId: seller.auth.currentUser!.id,
    input: NewContractInput(
      memberId: profile.id,
      totalSessions: 10,
      price: 500000,
      startDate: month,
    ),
  );
  final invites = MemberRepository(seller);
  final retired = await invites.issueInvitation(profile.id, email('pilot'));
  await invites.cancelInvitation(profile.id);
  expect(
    await RoleRepository(seller).verifyInviteCode(retired, email('pilot')),
    isFalse,
  );
  final code = await invites.issueInvitation(profile.id, email('pilot'));
  final member = await create('pilot');
  await RequiredDocuments(member).accept(member.auth.currentUser!.id);
  expect(await RoleRepository(member).claimMemberProfile(code), profile.id);
  expect(await RoleRepository(member).claimMemberProfile(code), isNull);
  expect(await member.from('admin_profiles').select('user_id'), isEmpty);
  final handover = HandoverRepository(admin, userId, center);
  final single = (await handover.load()).members.single;
  await handover.schedule(single, coach.auth.currentUser!.id);
  await handover.transfer(single, coach.auth.currentUser!.id);
  await coach.from('sessions').insert({
    'contract_id': contract.id,
    'scheduled_at': DateTime.utc(
      now.year,
      now.month,
      now.day,
      10,
    ).toIso8601String(),
    'status': 'done',
  });
  final settlement = await SettlementRepository(
    admin,
    userId,
    center,
  ).read(month);
  expect(
    settlement.trainers
        .singleWhere((t) => t.id == seller.auth.currentUser!.id)
        .sales,
    500000,
  );
  expect(
    settlement.trainers
        .singleWhere((t) => t.id == coach.auth.currentUser!.id)
        .lessons,
    1,
  );
  final payments = PaymentRepository(admin, scope);
  Future<PaymentContract> current() async =>
      (await payments.load(profile.id)).members.single.contracts.single;
  await payments.save(
    await current(),
    PaymentChange(
      PaymentAction.pay,
      amount: 300000,
      date: now,
      method: PayMethod.card,
    ),
  );
  final paid = await current();
  expect(paid.net, 300000);
  await payments.save(
    paid,
    PaymentChange(
      PaymentAction.refund,
      amount: 50000,
      date: now,
      entryId: paid.entries.single.id,
    ),
  );
  expect((await current()).net, 250000);
  final report = await ReportRepository(admin, scope).load(month);
  expect(buildReportWorkbook(report).take(2), [80, 75]);
  for (final client in [other, operator, member]) {
    await expectLater(
      client.rpc('member_recovery_book', params: {'p_center_id': center}),
      throwsA(isA<PostgrestException>()),
    );
    await expectLater(
      client.rpc(
        'center_recovery_report',
        params: {
          'p_center_id': center,
          'p_month': month.toIso8601String().substring(0, 10),
        },
      ),
      throwsA(isA<PostgrestException>()),
    );
  }
}
