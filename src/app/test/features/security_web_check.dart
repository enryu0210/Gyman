import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gyman/features/security/account_security.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

// 격리 테스트 계정만 사용한다. 등록 정보는 시험 메모리 안에서만 쓰고 콘솔과 결과 파일에 남기지 않는다.
final _keys = <String, String>{};
final _lastWindow = <String, int>{};

// 인증 앱의 동작을 확인하기 위한 표준 TOTP 시험 도우미다. 실서비스 앱에는 포함하지 않는다.
String _testNumber(String secret, int window) {
  const alphabet = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ234567';
  final bytes = <int>[];
  var buffer = 0;
  var bits = 0;
  for (final unit in secret.toUpperCase().replaceAll('=', '').split('')) {
    final value = alphabet.indexOf(unit);
    if (value < 0) throw StateError('가상 등록 키 형식 확인');
    buffer = (buffer << 5) | value;
    bits += 5;
    if (bits >= 8) {
      bits -= 8;
      bytes.add(buffer >> bits);
      buffer &= (1 << bits) - 1;
    }
  }
  final time = ByteData(8)..setUint32(4, window);
  final hash = Hmac(sha1, bytes).convert(time.buffer.asUint8List()).bytes;
  final start = hash.last & 15;
  final number =
      ByteData.sublistView(Uint8List.fromList(hash)).getUint32(start) &
      0x7fffffff;
  return (number % 1000000).toString().padLeft(6, '0');
}

Future<void> verifyLocalAdmin(SupabaseClient client) async {
  if (!Uri.parse(client.rest.url).host.endsWith('.localhost')) {
    throw StateError('격리 시험에서만 가능합니다.');
  }
  final security = SecurityRepository(client);
  final actor = client.auth.currentUser!.id;
  final state = await security.status();
  if (state == AccessStep.ready) return;
  expect(state, anyOf(AccessStep.enroll, AccessStep.challenge));
  await expectLater(security.devices(), throwsA(isA<PostgrestException>()));
  await expectLater(
    client.from('member_profiles').select('id'),
    throwsA(isA<PostgrestException>()),
  );
  String? id;
  if (state == AccessStep.enroll) {
    final issued = await security.startEnrollment();
    id = issued.id;
    _keys[actor] = issued.totp!.secret;
  }
  final secret = _keys[actor];
  if (secret == null) throw StateError('새 가상 계정이 필요합니다.');
  // 동일한 인증 번호가 재사용되지 않도록 새 시간 구간을 기다린다.
  int clock() => DateTime.now().millisecondsSinceEpoch;
  while (clock() % 30000 > 25000 || _lastWindow[actor] == clock() ~/ 30000) {
    await Future<void>.delayed(const Duration(milliseconds: 500));
  }
  final window = clock() ~/ 30000;
  _lastWindow[actor] = window;
  await security.verify(_testNumber(secret, window), enrollmentId: id);
  expect(await security.status(), AccessStep.ready);
}

Future<void> checkRemoteLogout(
  SupabaseClient first,
  SupabaseClient second,
  SupabaseClient outsider,
) async {
  final owner = SecurityRepository(first);
  final target = SecurityRepository(second);
  final current = (await owner.devices()).singleWhere(
    (device) => device.current,
  );
  final other = (await target.devices()).singleWhere(
    (device) => device.current,
  );
  expect(current.verified, isTrue);
  expect(other.verified, isTrue);
  expect(
    (await owner.devices()).any(
      (device) => device.id == other.id && !device.current,
    ),
    isTrue,
  );
  expect(await owner.endSession(current.id), isFalse);
  expect(await SecurityRepository(outsider).endSession(other.id), isFalse);
  expect(await owner.endSession(other.id), isTrue);
  expect(await target.status(), AccessStep.revoked);
  expect(await owner.status(), AccessStep.ready);
  expect(
    (await owner.devices()).any((device) => device.id == other.id),
    isFalse,
  );
}
