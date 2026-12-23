import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gyman/core/supabase/supabase_client.dart';
import 'package:gyman/domain/models/enums.dart';
import 'package:gyman/features/admin/support/support_inbox_providers.dart';
import 'package:gyman/features/admin/support/support_inbox_repository.dart';
import 'package:gyman/features/auth/auth_providers.dart';
import 'package:gyman/features/auth/role_repository.dart';
import 'package:gyman/features/settings/settings_repository.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mocktail/mocktail.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _Auth extends Mock implements GoTrueClient {}

class _Client extends Mock implements SupabaseClient {}

User _user(String id) => User(
  id: id,
  appMetadata: const {},
  userMetadata: const {},
  aud: 'test',
  createdAt: '',
);

const _a = (userId: 'admin-a', centerId: 'a', isServiceOperator: false);

void main() {
  late List<http.Request> requests;
  late _Client client;
  late _Auth auth;
  late Future<http.Response> Function(http.Request) respond;

  setUp(() {
    requests = [];
    respond = (request) async {
      const jsonHeaders = {'content-type': 'application/json'};
      if (request.method == 'HEAD') {
        return http.Response(
          '',
          200,
          request: request,
          headers: {'content-range': '*/1200'},
        );
      }
      if (request.method == 'PATCH') {
        return http.Response(
          '{"id":"ticket"}',
          200,
          request: request,
          headers: jsonHeaders,
        );
      }
      if (request.method == 'POST') {
        return http.Response('', 201, request: request);
      }
      final center = request.url.queryParameters['center_id'];
      return http.Response(
        jsonEncode([
          {'id': 'ticket', 'message': '문의 $center', 'status': 'open'},
        ]),
        200,
        request: request,
        headers: jsonHeaders,
      );
    };
    // 실제 PostgREST 요청을 만들되 네트워크로 나가기 전에 메모리에서 응답한다.
    final api = SupabaseClient(
      'https://example.invalid',
      'test',
      httpClient: MockClient((request) async {
        requests.add(request);
        return respond(request);
      }),
    );
    addTearDown(api.dispose);
    auth = _Auth();
    client = _Client();
    when(() => client.auth).thenReturn(auth);
    when(() => auth.currentUser).thenReturn(_user(_a.userId));
    when(
      () => client.from(any()),
    ).thenAnswer((call) => api.from(call.positionalArguments.single as String));
  });

  test('목록·정확한 미처리 건수·처리에 같은 센터를 지정하며 본문과 처리 시각은 보내지 않는다', () async {
    final inbox = SupportInboxRepository(client, _a);
    expect((await inbox.fetchAll()).single.message, '문의 eq.a');
    expect(await inbox.countOpen(), 1200);
    await inbox.markHandled('ticket');
    expect(requests.map((r) => r.method), ['GET', 'HEAD', 'PATCH']);
    for (final request in requests) {
      expect(request.url.queryParameters['center_id'], 'eq.a');
    }
    expect(
      requests.first.url.queryParameters['order'],
      startsWith('status.desc.nullslast,created_at.desc'),
    );
    expect(requests[1].url.queryParameters['status'], 'eq.open');
    expect(requests.last.url.queryParameters, containsPair('id', 'eq.ticket'));
    expect(requests.last.url.queryParameters['status'], 'eq.open');
    expect(jsonDecode(requests.last.body), {'status': 'handled'});
  });

  test('센터 미지정·계정 전환 시 요청을 보내지 않으며 별도 운영 권한만 전체 조회한다', () async {
    final unassigned = SupportInboxRepository(client, (
      userId: _a.userId,
      centerId: null,
      isServiceOperator: false,
    ));
    await expectLater(unassigned.fetchAll(), throwsStateError);
    when(() => auth.currentUser).thenReturn(_user('other'));
    await expectLater(
      SupportInboxRepository(client, _a).markHandled('ticket'),
      throwsStateError,
    );
    expect(requests, isEmpty);
    final operator = SupportInboxRepository(client, (
      userId: 'other',
      centerId: null,
      isServiceOperator: true,
    ));
    await operator.fetchAll();
    expect(
      requests.single.url.queryParameters.containsKey('center_id'),
      isFalse,
    );
    await operator.fetchAll(unassignedOnly: true);
    expect(requests.last.url.queryParameters['center_id'], 'is.null');
    expect(
      requests.last.url.queryParameters['select'],
      isNot(contains('user_id')),
    );
  });

  test('트레이너를 겸해도 활성 관리자 프로필에서 관리 센터를 판정한다', () async {
    respond = (r) async {
      final rows = switch (r.url.pathSegments.last) {
        'admin_profiles' => [
          {'center_id': 'a', 'is_service_operator': false},
        ],
        'trainer_profiles' => [
          {'user_id': _a.userId},
        ],
        _ => [],
      };
      return http.Response(
        jsonEncode(rows),
        200,
        request: r,
        headers: {'content-type': 'application/json'},
      );
    };
    final role = await RoleRepository(client).getRoleInfo();
    expect(role.role, UserRole.trainer);
    expect(role.isAdmin, isTrue);
    expect(role.adminCenterId, 'a');
    expect(role.isServiceOperator, isFalse);
    expect(role.resolvedForUserId, _a.userId);
    for (final request in requests) {
      expect(request.url.queryParameters['deleted_at'], 'is.null');
      expect(request.url.queryParameters['user_id'], 'eq.admin-a');
    }
  });

  test('운영자 표시가 있어도 회원이나 트레이너를 겸하면 운영자 권한을 주지 않는다', () async {
    for (final other in [null, 'trainer_profiles', 'member_profiles']) {
      respond = (request) async {
        final table = request.url.pathSegments.last;
        final rows = [
          if (table == 'admin_profiles')
            {'center_id': null, 'is_service_operator': true},
          if (table == other) {'user_id': _a.userId},
        ];
        return http.Response(
          jsonEncode(rows),
          200,
          request: request,
          headers: {'content-type': 'application/json'},
        );
      };
      final info = await RoleRepository(client).getRoleInfo();
      expect(
        info.managementAccess,
        other == null ? ManagementAccess.service : ManagementAccess.none,
      );
    }
  });

  test('문의 작성 시 소속과 역할을 보내지 않는다', () async {
    await SettingsRepository(client).submitInquiry(message: '  센터 문의  ');
    final payload = jsonDecode(requests.single.body) as Map;
    expect(
      payload.keys,
      unorderedEquals(['user_id', 'message', 'app_version']),
    );
    expect(payload['message'], '센터 문의');
  });

  group('같은 앱에서 계정과 센터가 바뀔 때', () {
    late ProviderContainer app;
    final account = StateProvider<String>((_) => _a.userId);
    final info = StateProvider<UserRoleInfo>(
      (_) => const UserRoleInfo(
        role: UserRole.trainer,
        isAdmin: true,
        adminCenterId: 'a',
        resolvedForUserId: 'admin-a',
      ),
    );

    setUp(() async {
      app = ProviderContainer(
        overrides: [
          supabaseClientProvider.overrideWithValue(client),
          authStateProvider.overrideWith(
            (ref) => Stream.value(_user(ref.watch(account))),
          ),
          currentRoleInfoProvider.overrideWith((ref) async => ref.watch(info)),
        ],
      );
      addTearDown(app.dispose);
      await app.read(authStateProvider.future);
      await app.read(currentRoleInfoProvider.future);
      // 화면에서 계속 구독하는 상황을 재현해 계정 교체 때 캐시가 남는지 확인한다.
      app.listen(supportInquiriesProvider, (_, _) {});
      app.listen(openInquiryCountProvider, (_, _) {});
      app.listen(markInquiryHandledControllerProvider, (_, _) {});
      await app.read(markInquiryHandledControllerProvider.future);
      await app.read(openInquiryCountProvider.future);
      await app.read(supportInquiriesProvider.future);
    });

    test('겸직 관리자의 이전 판정과 새 로그인이 섞이면 목록과 배지를 비운다', () async {
      expect(app.read(supportScopeProvider), _a);
      expect(await app.read(openInquiryCountProvider.future), 1200);
      when(() => auth.currentUser).thenReturn(_user('admin-b'));
      app.read(account.notifier).state = 'admin-b';
      await app.read(authStateProvider.future);
      expect(await app.read(supportInquiriesProvider.future), isEmpty);
      expect(await app.read(openInquiryCountProvider.future), 0);
      app.read(info.notifier).state = const UserRoleInfo(
        role: UserRole.admin,
        isAdmin: true,
        adminCenterId: 'b',
      ).forUser('admin-b');
      await app.read(currentRoleInfoProvider.future);
      expect(
        (await app.read(supportInquiriesProvider.future)).single.message,
        '문의 eq.b',
      );
      await app
          .read(markInquiryHandledControllerProvider.notifier)
          .markHandled('ticket', _a);
      expect(requests.where((r) => r.method == 'PATCH'), isEmpty);
    });

    test('같은 계정에서 담당 센터를 변경하거나 관리자 권한을 해제하면 캐시가 갱신된다', () async {
      app.read(info.notifier).state = const UserRoleInfo(
        role: UserRole.admin,
        isAdmin: true,
        adminCenterId: 'b',
      ).forUser(_a.userId);
      await app.read(currentRoleInfoProvider.future);
      expect(
        (await app.read(supportInquiriesProvider.future)).single.message,
        '문의 eq.b',
      );
      await app.read(openInquiryCountProvider.future);
      expect(requests.last.url.queryParameters['center_id'], 'eq.b');
      app.read(info.notifier).state = const UserRoleInfo(
        role: UserRole.trainer,
        isAdmin: false,
      ).forUser(_a.userId);
      await app.read(currentRoleInfoProvider.future);
      expect(app.read(supportScopeProvider), isNull);
      expect(await app.read(openInquiryCountProvider.future), 0);
      expect(await app.read(supportInquiriesProvider.future), isEmpty);
    });

    test('다른 기기에서 먼저 처리한 0건 응답은 오류로 표시하고 배지와 목록을 다시 읽는다', () async {
      requests.clear();
      respond = (r) async {
        if (r.method == 'PATCH') {
          return http.Response(
            '{"code":"PGRST116","message":"0 rows"}',
            406,
            request: r,
            headers: {'content-type': 'application/json'},
          );
        }
        if (r.method == 'HEAD') {
          return http.Response(
            '',
            200,
            request: r,
            headers: {'content-range': '*/0'},
          );
        }
        return http.Response(
          '[]',
          200,
          request: r,
          headers: {'content-type': 'application/json'},
        );
      };
      await app
          .read(markInquiryHandledControllerProvider.notifier)
          .markHandled('ticket', _a);
      expect(app.read(markInquiryHandledControllerProvider).hasError, isTrue);
      expect(await app.read(openInquiryCountProvider.future), 0);
      expect(await app.read(supportInquiriesProvider.future), isEmpty);
      expect(
        requests.map((r) => r.method),
        unorderedEquals(['PATCH', 'GET', 'HEAD']),
      );
    });
  });
}
