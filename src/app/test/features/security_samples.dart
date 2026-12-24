import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gyman/features/auth/auth_providers.dart';
import 'package:gyman/features/security/account_security.dart';

// 오프라인 화면 표본의 가상 사용자만 인증 완료로 설정한다. 실제 앱의 인증 조건은 그대로 둔다.
List<Override> sampleSecurity() => [
  accountCheckProvider.overrideWith((ref) async {
    final id = ref.watch(authStateProvider).asData?.value?.id;
    return id == null ? null : (userId: id, step: AccessStep.ready);
  }),
  securityNoticesProvider.overrideWith((ref) async => []),
  deviceListProvider.overrideWith((ref) async => []),
];
