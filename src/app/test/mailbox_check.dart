// 실제 메일을 발송하지 않도록 로컬 인증 서버와 Mailpit 두 주소를 고정한다.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _LocalStorage implements GotrueAsyncStorage {
  final _data = <String, String>{};
  @override
  Future<String?> getItem({required String key}) async => _data[key];
  @override
  Future<void> setItem({required String key, required String value}) async {
    _data[key] = value;
  }

  @override
  Future<void> removeItem({required String key}) async {
    _data.remove(key);
  }
}

const _auth = 'http://127.0.0.1:28399';
const _inbox = 'http://127.0.0.1:58324/api/v1';
// 센터 구성은 도메인 루트로, 이전 웹 베타는 저장소 경로로 돌아온다.
const _return = bool.fromEnvironment('GYMAN_CENTER_WEB')
    ? 'http://127.0.0.1:58300/'
    : 'http://127.0.0.1:58300/Gyman/';

Future<Map<String, dynamic>> _json(HttpClient http, String url) async {
  final request = await http.getUrl(Uri.parse(url));
  request.followRedirects = false;
  final response = await request.close();
  expect(response.statusCode, 200);
  return jsonDecode(await response.transform(utf8.decoder).join());
}

Future<Uri> _openMail(HttpClient http, String address, String type) async {
  for (var tries = 0; tries < 30; tries++) {
    final inbox = await _json(http, '$_inbox/messages');
    for (final message in inbox['messages']) {
      if (message['To'][0]['Address'] != address) continue;
      final mail = await _json(http, '$_inbox/message/${message["ID"]}');
      final links = RegExp('href="([^"]+)"').allMatches(mail['HTML']);
      for (final link in links) {
        final url = Uri.parse(link.group(1)!.replaceAll('&amp;', '&'));
        if (url.queryParameters['type'] != type) continue;
        if (url.origin != _auth || url.path != '/verify') {
          throw StateError('로컬 인증 주소만 허용합니다.');
        }
        final request = await http.getUrl(url);
        request.followRedirects = false;
        final response = await request.close();
        final redirect = Uri.parse(response.headers.value('location')!);
        await response.drain<void>();
        expect(redirect.resolve('.').toString(), _return);
        expect(redirect.queryParameters.containsKey('code'), isTrue);
        return redirect;
      }
    }
    await Future<void>.delayed(const Duration(milliseconds: 350));
  }
  throw StateError('격리 메일함에서 인증 링크를 찾지 못했습니다.');
}

void main() {
  test(
    '메일 링크로 가입을 인증한 뒤 비밀번호를 바꾸고 다시 로그인한다',
    () async {
      final http = HttpClient();
      addTearDown(() => http.close(force: true));
      expect(
        (await _json(http, '$_auth/settings'))['mailer_autoconfirm'],
        false,
      );
      final auth = GoTrueClient(
        url: _auth,
        asyncStorage: _LocalStorage(),
        autoRefreshToken: false,
      );
      addTearDown(auth.dispose);
      final run = DateTime.now().microsecondsSinceEpoch;
      final email = 'mail-$run@example.invalid';
      final password = 'Local-$run!';
      final signup = await auth.signUp(
        email: email,
        password: password,
        emailRedirectTo: _return,
      );
      expect(signup.session, isNull);
      await auth.getSessionFromUrl(await _openMail(http, email, 'signup'));
      expect(auth.currentUser?.emailConfirmedAt, isNotNull);
      await auth.signOut();
      await auth.resetPasswordForEmail(email, redirectTo: _return);
      final event = auth.onAuthStateChange.firstWhere(
        (e) => e.event == AuthChangeEvent.passwordRecovery,
      );
      await auth.getSessionFromUrl(await _openMail(http, email, 'recovery'));
      await event.timeout(const Duration(seconds: 5));
      await auth.updateUser(UserAttributes(password: 'New-$password'));
      await auth.signOut();
      await auth.signInWithPassword(email: email, password: 'New-$password');
      expect(auth.currentUser?.email, email);
    },
    timeout: const Timeout(Duration(minutes: 1)),
  );
}
