// 실제 인증·저장소·DB를 쓰므로 임의 서버 주소를 받지 않는다. 매 실행마다 새 로컬 계정을 쓴다.
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gyman/core/config/app_info.dart';
import 'package:gyman/core/config/env.dart';
import 'package:gyman/features/legal/required_documents.dart';
import 'package:gyman/core/supabase/supabase_client.dart';
import 'package:gyman/domain/booking_hours.dart';
import 'package:gyman/domain/models/enums.dart';
import 'package:gyman/features/auth/auth_providers.dart';
import 'package:gyman/features/auth/auth_repository.dart';
import 'package:gyman/features/auth/role_repository.dart';
import 'package:gyman/features/member/booking/member_booking_repository.dart';
import 'package:gyman/features/settings/settings_repository.dart';
import 'package:gyman/features/trainer/booking/working_hours_repository.dart';
import 'package:gyman/features/trainer/contract/contract_repository.dart';
import 'package:gyman/features/trainer/member/member_repository.dart';
import 'package:gyman/features/trainer/session_log/session_repository.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'features/ai_guidance_web_check.dart';
import 'features/attachment_web_check.dart';
import 'features/center_web_check.dart';
import 'features/operations_web_check.dart';
import 'features/security_web_check.dart';
import 'features/condition_web_check.dart';
import 'features/sensitive_consent_web_check.dart';
import 'features/handover_web_check.dart';
import 'features/pre_session_web_check.dart';

// Supabase는 호스트 첫 부분이 같으면 브라우저 탭 간에 로그인 세션을 공유한다.
// 서로 다른 브라우저를 재현하려고 각 계정에 독립된 루프백 호스트를 쓴다.
int _clientNumber = 0;
const _anon = String.fromEnvironment('LOCAL_ANON_KEY');
const _run = String.fromEnvironment('LOCAL_RUN');
const _password = String.fromEnvironment('LOCAL_PASSWORD');

String _email(String role) => 'gyman-$_run-$role@example.com';

// 여러 계정을 동시에 열기 때문에 인증용 일회성 코드는 클라이언트마다 격리한다.
class _SessionStorage implements GotrueAsyncStorage {
  final _values = <String, String>{};
  @override
  Future<String?> getItem({required String key}) async => _values[key];

  @override
  Future<void> setItem({required String key, required String value}) async {
    _values[key] = value;
  }

  @override
  Future<void> removeItem({required String key}) async {
    _values.remove(key);
  }
}

SupabaseClient _client({bool legacy = false}) {
  final client = SupabaseClient(
    'http://gyman${++_clientNumber}.localhost:58321',
    _anon,
    headers: Env.centerWeb && !legacy ? Env.centerHeaders : const {},
    authOptions: AuthClientOptions(pkceAsyncStorage: _SessionStorage()),
  );
  addTearDown(client.dispose);
  return client;
}

// 소셜 제공자 대신 이메일은 일회용 확인·복구 코드와 새 비밀번호 로그인을 끝까지 검증한다.
Future<void> _checkLocalVerification() async {
  // 외부 서비스는 열지 않는다. SDK가 만든 인증 시작 주소와 복귀 주소만 검증한다.
  for (final provider in [OAuthProvider.google, OAuthProvider.kakao]) {
    final social = _client();
    final target = webAuthReturnUrl(Uri.base);
    final response = await social.auth.getOAuthSignInUrl(
      provider: provider,
      redirectTo: target,
    );
    final uri = Uri.parse(response.url);
    expect(uri.host, endsWith('.localhost'));
    expect(uri.queryParameters['provider'], provider.name);
    expect(uri.queryParameters['redirect_to'], target);
    expect(uri.queryParameters['code_challenge'], isNotEmpty);
  }
  final registration = _client();
  const signup = String.fromEnvironment('LOCAL_REGISTRATION');
  await registration.auth.verifyOTP(type: OtpType.signup, tokenHash: signup);
  expect(registration.auth.currentUser?.email, _email('signup'));
  expect(registration.auth.currentUser?.emailConfirmedAt, isNotNull);
  final recovery = _client();
  final auth = AuthRepository(recovery);
  final event = auth.onPasswordRecovery().first.timeout(
    const Duration(seconds: 5),
  );
  await recovery.auth.verifyOTP(
    type: OtpType.recovery,
    tokenHash: const String.fromEnvironment('LOCAL_RECOVERY'),
  );
  await event;
  expect(recovery.auth.currentUser?.email, _email('recovery'));
  final changed = 'A1!$_password';
  await auth.updatePassword(changed);
  await auth.signOut();
  await auth.signInWithPassword(email: _email('recovery'), password: changed);
  expect(recovery.auth.currentUser?.email, _email('recovery'));
}

Future<SupabaseClient> _login(String role) async {
  final client = _client();
  await client.auth.signInWithPassword(
    email: _email(role),
    password: _password,
  );
  await verifyLocalAdmin(client);
  if (Env.centerWeb) {
    final account = client.auth.currentUser!.id;
    final docs = RequiredDocuments(client);
    if (!await docs.current(account)) {
      await _expectDenied(client, 'PT403');
      await docs.accept(account);
    }
    if (role == 'operator') {
      // 같은 계정으로도 구버전은 재동의 후의 권한을 그대로 사용할 수 없다.
      final old = _client(legacy: true);
      await old.auth.signInWithPassword(
        email: _email(role),
        password: _password,
      );
      await _expectDenied(old, 'PT426');
    }
  }
  return client;
}

Future<void> _expectDenied(SupabaseClient client, String code) async {
  await expectLater(
    client.from('member_profiles').select('id'),
    throwsA(isA<PostgrestException>().having((e) => e.code, '차단 사유', code)),
  );
}

Future<SupabaseClient> _join(
  String role,
  String code, {
  required bool sensitive,
}) async {
  final client = _client();
  final container = ProviderContainer(
    overrides: [
      supabaseClientProvider.overrideWithValue(client),
      isSupabaseReadyProvider.overrideWithValue(true),
    ],
  );
  addTearDown(container.dispose);
  final login = container.listen(signInControllerProvider, (_, _) {});
  await container.read(signInControllerProvider.future);
  await container
      .read(signInControllerProvider.notifier)
      .signUp(
        email: _email(role),
        password: _password,
        inviteCode: code,
        sensitiveAgreed: sensitive,
      );
  expect(login.read().error, isNull);
  expect((await RoleRepository(client).getRoleInfo()).role, UserRole.member);
  await SettingsRepository(client).recordConsent();
  final record = await client.from('user_consents').select().single();
  expect(record['terms_version'], kTermsVersion);
  expect(record['privacy_version'], kPrivacyVersion);
  expect(
    record['sensitive_version'],
    sensitive ? kSensitiveConsentVersion : null,
  );
  expect(record['sensitive_agreed_at'] != null, sensitive);
  return client;
}

Future<void> _checkBookings(
  SupabaseClient coach,
  SupabaseClient first,
  SupabaseClient second,
) async {
  final id = coach.auth.currentUser!.id;
  final hours = WorkingHoursRepository(coach, id);
  final a = MemberBookingRepository(first);
  final b = MemberBookingRepository(second);
  final aContract = (await a.listBookableContracts()).single.contractId;
  final bContract = (await b.listBookableContracts()).single.contractId;
  final day = DateTime.now().add(const Duration(days: 3));
  Future<BookingAvailability> available() =>
      b.availability(contractId: bContract, day: day);
  expect(await hours.loadWeek(), isNull);
  expect((await available()).configured, isFalse);
  final week = List<WorkingHours?>.filled(7, null);
  week[day.weekday - 1] = WorkingHours(900, 1080);
  await hours.saveWeek(week);
  final again = await _login('coach');
  final settings = WorkingHoursRepository(again, id);
  expect((await settings.loadWeek())![day.weekday - 1]!.end, 1080);
  // 다른 세션에서 저장한 휴게 시간과 휴무일을 이전에 열어 둔 신청 창에도 강제한다.
  week[day.weekday - 1] = WorkingHours(900, 1020, rest: WorkBreak(950, 970));
  await settings.saveWeek(week);
  expect((await hours.loadWeek())![day.weekday - 1]!.rest!.start, 950);
  expect((await available()).minutes, [900, 970]);
  final closed = throwsA(
    isA<PostgrestException>().having((e) => e.code, '시간 변경', 'PT422'),
  );
  await expectLater(
    b.requestBooking(
      contractId: bContract,
      scheduledAt: bookingStart(day, 910),
    ),
    closed,
  );
  await settings.setDayOff(day, closed: true);
  await settings.setDayOff(day, closed: true);
  expect(await hours.loadDaysOff(), [DateTime(day.year, day.month, day.day)]);
  expect((await available()).minutes, isEmpty);
  await expectLater(
    b.requestBooking(
      contractId: bContract,
      scheduledAt: bookingStart(day, 900),
    ),
    closed,
  );
  await settings.setDayOff(day, closed: false);
  expect((await available()).minutes, [900, 970]);
  week[day.weekday - 1] = WorkingHours(900, 1020);
  await settings.saveWeek(week);
  expect((await available()).minutes, [900, 910, 920, 930, 940, 950, 960, 970]);

  final requested = await a.requestBooking(
    contractId: aContract,
    scheduledAt: bookingStart(day, 900),
  );
  final overlap = throwsA(
    isA<PostgrestException>().having((e) => e.code, '거절 사유', 'PT409'),
  );
  await expectLater(
    b.requestBooking(
      contractId: bContract,
      scheduledAt: bookingStart(day, 930),
    ),
    overlap,
  );
  expect((await available()).minutes, [950, 960, 970]);
  final next = await b.requestBooking(
    contractId: bContract,
    scheduledAt: bookingStart(day, 950),
  );
  final teacher = SessionRepository(coach);
  await expectLater(
    teacher.approveRequest(
      sessionId: next.id,
      newScheduledAt: bookingStart(day, 930),
    ),
    overlap,
  );
  expect((await b.listMyBookings()).single.status, SessionStatus.requested);
  await b.cancelRequest(next.id);
  await a.cancelRequest(requested.id);
  final retry = await b.requestBooking(
    contractId: bContract,
    scheduledAt: bookingStart(day, 930),
  );
  await teacher.rejectRequest(retry.id);
  expect(await b.listMyBookings(), isEmpty);

  // 같은 시간에 두 브라우저 세션이 신청하면 저장 성공은 한 건이어야 한다.
  Future<bool> reserve(MemberBookingRepository owner, String contract) async {
    try {
      await owner.requestBooking(
        contractId: contract,
        scheduledAt: bookingStart(day, 900),
      );
      return true;
    } on PostgrestException catch (e) {
      if (e.code != 'PT409') rethrow;
      return false;
    }
  }

  final won = await Future.wait([reserve(a, aContract), reserve(b, bContract)]);
  expect(won.where((ok) => ok), hasLength(1));
  if (won.last) {
    await b.cancelRequest((await b.listMyBookings()).single.id);
    await reserve(a, aContract);
  }
  final sessionId = (await a.listMyBookings()).single.id;
  await teacher.approveRequest(sessionId: sessionId);
  expect((await a.listMyBookings()).single.status, SessionStatus.scheduled);
  expect((await a.listBookableContracts()).single.remainingSessions, 10);
  await teacher.updateRecord(
    sessionId: sessionId,
    trainerId: id,
    previousStatus: SessionStatus.scheduled,
    input: UpdateSessionRecordInput(
      scheduledAt: bookingStart(day, 900),
      exercises: const [],
      condition: 'good',
      nextMemo: '다음 수업 전용 메모',
    ),
  );
  expect((await a.listBookableContracts()).single.remainingSessions, 9);
  await checkRemoteLogout(coach, again, first);
}

Future<void> _checkDeletion(
  SupabaseClient coach,
  SupabaseClient first,
  String profile,
  String invite,
) async {
  final uid = first.auth.currentUser!.id;
  final coachId = coach.auth.currentUser!.id;
  await first.from('self_workout_logs').insert({'workout': '걷기'});
  await first.from('messages').insert({
    'sender_id': uid,
    'receiver_id': coachId,
    'content': '질문',
  });
  await coach.from('messages').insert({
    'sender_id': coachId,
    'receiver_id': uid,
    'content': '답변',
  });
  await first.storage
      .from('chat-images')
      .uploadBinary(
        '$uid/test.jpg',
        Uint8List.fromList([255, 216, 255, 217]),
        fileOptions: const FileOptions(contentType: 'image/jpeg'),
      );
  await expectLater(
    SettingsRepository(coach).deleteAccount(reason: '테스트'),
    throwsA(isA<SettingsFailure>()),
  );
  // 실제 로그와 검수 내역이 있는 회원을 탈퇴시켜 선택한 자료만 지워지는지 확인한다.
  final logs = coach.from('ai_call_logs');
  final notices = coach.from('outgoing_notifications');
  final before = await notices
      .select('id, content, status, approved_at, sent_at, read_at, updated_at')
      .eq('target_member_id', profile)
      .order('id');
  expect(before, isNotEmpty);
  expect(await logs.select('id').eq('member_id', profile), isNotEmpty);
  await SettingsRepository(first).deleteAccount(reason: 'web-$_run');
  expect(await logs.select('id').eq('member_id', profile), isEmpty);
  final after = await notices
      .select('id, content, status, approved_at, sent_at, read_at, updated_at')
      .eq('target_member_id', profile)
      .order('id');
  expect(after, before);
  await expectLater(_login('one'), throwsA(isA<AuthException>()));
  final row = await coach
      .from('member_profiles')
      .select()
      .eq('id', profile)
      .single();
  expect(row['name'], '(탈퇴한 회원)');
  expect(row['phone'], isNull);
  expect(row['user_id'], isNull);
  expect(row['invite_code'], isNull);
  expect(await coach.from('messages').select().eq('sender_id', uid), isEmpty);
  expect(
    (await ContractRepository(
      coach,
    ).listStatusForMember(profile)).single.remainingSessions,
    9,
  );
  expect(
    (await SessionRepository(
      coach,
    ).listRecentForMember(profile)).single.session.status,
    SessionStatus.done,
  );
  final fresh = _client();
  await fresh.auth.signUp(email: _email('one'), password: _password);
  expect(fresh.auth.currentUser!.id, isNot(uid));
  if (Env.centerWeb) await _expectDenied(fresh, 'PT403');
  expect(await fresh.from('user_consents').select(), isEmpty);
  // 소셜 로그인 이후처럼 선택 동의를 전달하지 않는 경우의 실제 DB 기본값을 검사한다.
  await SettingsRepository(fresh).recordConsent();
  expect(await RoleRepository(fresh).claimMemberProfile(invite), isNull);
  expect(await fresh.from('pt_contracts').select(), isEmpty);
  final consent = await fresh.from('user_consents').select().single();
  expect(consent['sensitive_version'], isNull);
  expect(consent['sensitive_agreed_at'], isNull);
  // 연결 화면에서 명시적으로 체크한 경우 최초 미선택 상태만 보완한다.
  await SettingsRepository(fresh).recordConsent(sensitiveAgreed: true);
  final optedIn = await fresh.from('user_consents').select().single();
  expect(optedIn['sensitive_version'], kSensitiveConsentVersion);
  expect(optedIn['agreed_at'], consent['agreed_at']);
  await SettingsRepository(fresh).submitInquiry(message: 'guest-$_run');
  await SettingsRepository(fresh).deleteAccount(reason: '미연결 테스트');
}

void main() {
  test(
    '로컬 Supabase에서 두 센터의 회원 가입·안내 검수·탈퇴와 재가입까지',
    () async {
      expect(_run, matches(RegExp(r'^[a-f0-9]{12}$')));
      expect(_anon, isNotEmpty);
      expect(_password, isNotEmpty);
      await _checkLocalVerification();
      final coach = await _login('coach');
      final other = await _login('other');
      final members = MemberRepository(coach);
      final contracts = ContractRepository(coach);
      await expectLater(
        members.addMember(
          const NewMemberInput(name: '미확인', offlineConsentConfirmed: false),
        ),
        throwsA(
          isA<PostgrestException>().having((e) => e.code, '동의 누락', '23514'),
        ),
      );
      final old = (await members.listForCurrentTrainer()).single;
      expect(old.offlineConsentConfirmedAt, isNull);
      if (Env.centerWeb) {
        expect((await members.findById(old.id))?.id, old.id);
        expect(await MemberRepository(other).findById(old.id), isNull);
        final report = {
          'p_center': old.centerId,
          'p_start': '2026-12-01',
          'p_report': 'monthly',
        };
        await coach.rpc('record_center_export', params: report);
        await expectLater(
          other.rpc('record_center_export', params: report),
          throwsA(isA<PostgrestException>()),
        );
      }
      final confirmed = await members.updateMember(
        old.id,
        UpdateMemberInput(
          name: old.name,
          aiConsent: false,
          confirmOfflineConsent: true,
        ),
      );
      expect(confirmed.offlineConsentConfirmedAt, isNotNull);
      final renamed = await members.updateMember(
        old.id,
        const UpdateMemberInput(name: '이전 회원 수정', aiConsent: false),
      );
      expect(
        renamed.offlineConsentConfirmedAt,
        confirmed.offlineConsentConfirmedAt,
      );
      final profiles = [
        for (final name in ['가', '나'])
          await members.addMember(
            NewMemberInput(
              name: name,
              phone: '000',
              aiConsent: true,
              offlineConsentConfirmed: true,
            ),
          ),
      ];
      for (final member in profiles) {
        expect(member.offlineConsentConfirmedAt, isNotNull);
        await contracts.addContract(
          trainerId: coach.auth.currentUser!.id,
          input: NewContractInput(
            memberId: member.id,
            totalSessions: 10,
            startDate: DateTime.now(),
          ),
        );
      }
      final firstCode = await members.issueInvitation(
        profiles.first.id,
        _email('one'),
      );
      final secondCode = await members.issueInvitation(
        profiles.last.id,
        _email('two'),
      );
      expect(
        await RoleRepository(
          _client(),
        ).verifyInviteCode(firstCode, _email('two')),
        isFalse,
      );
      final first = await _join('one', firstCode, sensitive: true);
      final second = await _join('two', secondCode, sensitive: false);
      await checkCenterAccess(
        member: first,
        coach: coach,
        other: other,
        message: _run,
      );
      await _checkBookings(coach, first, second);
      await checkConditionNotes(
        coach: coach,
        member: first,
        otherMember: second,
        otherTrainer: other,
        memberId: profiles.first.id,
      );
      await checkSensitiveConsent(
        member: first,
        coach: coach,
        other: second,
        memberId: profiles.first.id,
      );
      final attachment = await checkAttachments(
        coach,
        first,
        second,
        profiles.first.id,
      );
      await checkHandover(
        coach: coach,
        successor: await _login('successor'),
        member: first,
        profileId: profiles.first.id,
      );
      await checkPreSessionNotices(
        coach: coach,
        successor: await _login('successor'),
        member: second,
        profileId: profiles.last.id,
      );
      await checkAiGuidance(
        coach: coach,
        successor: await _login('successor'),
        otherTrainer: other,
        otherMember: second,
        email: _email,
        join: _join,
      );
      await _checkDeletion(coach, first, profiles.first.id, firstCode);
      // 트레이너 본인 권한으로도 탈퇴한 회원에게 보냈던 사진이 사라졌는지 확인한다.
      await expectLater(
        coach.storage.from('chat-images').download(attachment),
        throwsA(isA<StorageException>()),
      );
      final operator = await _login('operator');
      await expectLater(
        operator.rpc('center_ai_usage'),
        throwsA(isA<PostgrestException>()),
      );
      await checkOperatorAccess(operator, coach, _run);
      await checkOperations(operator, other, _email, (role) async {
        final client = _client();
        await client.auth.signUp(email: _email(role), password: _password);
        return client;
      });
    },
    timeout: const Timeout(Duration(minutes: 3)),
  );
}
