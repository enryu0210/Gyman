/// 인증 관련 Riverpod provider 모음 + 로그인 액션 컨트롤러.
///
/// **구성:**
///   - [authRepositoryProvider]   : Supabase Auth 래퍼
///   - [roleRepositoryProvider]   : 역할 판정 repository
///   - [authStateProvider]        : User? 스트림 (auth 상태 변경 자동 반영)
///   - [currentRoleProvider]      : 현재 사용자 역할 (FutureProvider, user 변경 시 재계산)
///   - [signInControllerProvider] : 로그인 액션 + `AsyncValue<void>` 상태
///
/// **Supabase 미설정 환경(테스트/키 빈 상태) 대응:**
///   [Env.isSupabaseConfigured] 가 false면 인증 관련 stream/future가 즉시 null/완료를
///   반환하도록 분기. UI는 로그인 화면에 "Supabase 미설정" 안내를 띄운다.
library;

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/config/env.dart';
import '../../core/supabase/supabase_client.dart';
import '../../domain/models/enums.dart';
import '../legal/required_documents.dart';
import '../settings/settings_repository.dart';
import '../settings/settings_providers.dart';
import '../security/account_security.dart';
import 'auth_repository.dart';
import 'role_repository.dart';

/// Supabase 초기화 완료 여부.
/// 미설정 시 auth 관련 호출이 모두 안전한 기본값을 반환하도록 게이트로 사용.
final isSupabaseReadyProvider = Provider<bool>((ref) {
  return Env.isSupabaseConfigured;
});

/// 인증 repository.
/// Supabase 미설정 시에도 인스턴스는 만들지만, 내부 호출이 실패하면
/// AuthFailure로 변환되어 UI가 안전하게 표시함.
final authRepositoryProvider = Provider<AuthRepository>((ref) {
  final client = ref.watch(supabaseClientProvider);
  return AuthRepository(client);
});

/// 역할 판정 repository.
final roleRepositoryProvider = Provider<RoleRepository>((ref) {
  final client = ref.watch(supabaseClientProvider);
  return RoleRepository(client);
});

/// 현재 인증 상태 스트림.
/// Supabase 미설정 시 항상 null 발행 (로그인 화면 유지).
final authStateProvider = StreamProvider<User?>((ref) {
  if (!ref.watch(isSupabaseReadyProvider)) {
    return Stream<User?>.value(null);
  }
  return ref.watch(authRepositoryProvider).authStateChanges();
});

/// 역할 + 관리자 겸직을 한 번에 판정한 결과(단일 소스).
/// authStateProvider가 변할 때마다 재계산 → 로그인/로그아웃 즉시 반영.
///
/// [currentRoleProvider]와 [isAdminProvider]가 모두 이 provider 에서 파생되어,
/// 둘이 항상 같은 쿼리·같은 인증 컨텍스트의 값을 본다(콜드 스타트 레이스 방지).
final currentRoleInfoProvider = FutureProvider<UserRoleInfo>((ref) async {
  final user = ref.watch(authStateProvider).value;
  if (user == null) return UserRoleInfo.none;
  if (!ref.watch(isSupabaseReadyProvider)) return UserRoleInfo.none;

  // 인증 절차가 끝나기 전에 업무 프로필을 요청하면 차단 응답을 미가입 상태로 오인할 수 있다.
  final repository = ref.watch(roleRepositoryProvider);
  final check = await ref.watch(accountCheckProvider.future);
  if (check?.userId != user.id || check?.step != AccessStep.ready) {
    return UserRoleInfo.none;
  }
  return repository.getRoleInfo();
});

/// 현재 사용자 역할.
///
/// 반환:
///   - data: UserRole? (null은 "역할 미정" — 프로필 미생성 케이스)
///   - loading: 판정 중
///   - error: DB 조회 실패
final currentRoleProvider = FutureProvider<UserRole?>((ref) async {
  final info = await ref.watch(currentRoleInfoProvider.future);
  return info.role;
});

/// 계정 전환이나 역할 갱신 중에는 이전 계정의 관리 화면을 렌더링하지 않는다.
typedef ManagementScope = ({
  String userId,
  String? centerId,
  bool isServiceOperator,
});

final managementScopeProvider = Provider<ManagementScope?>((ref) {
  final id = ref.watch(authStateProvider).asData?.value?.id;
  final role = ref.watch(currentRoleInfoProvider);
  // 강제 새로고침 도중에는 이전 관리자 정보가 남아 있어도 업무 화면을 숨긴다.
  final info = role.asData?.value;
  if (role.isLoading ||
      id == null ||
      info == null ||
      info.resolvedForUserId != id ||
      info.managementAccess == ManagementAccess.none) {
    return null;
  }
  return (
    userId: id,
    centerId: info.adminCenterId,
    isServiceOperator: info.managementAccess == ManagementAccess.service,
  );
});

/// 현재 사용자가 센터 관리자 권한을 가지는가(겸직 포함).
///
/// [currentRoleProvider]는 우선순위상 하나의 역할만 돌려주므로(trainer>admin>member),
/// 트레이너 겸 관리자는 role=trainer 가 된다. 관리자 대시보드 진입 메뉴 노출과
/// 라우터의 `/admin/*` 접근 허용은 이 값으로 판정한다 — 역할과 한 쿼리에서 같이
/// 결정되므로 "trainer 인데 isAdmin=false" 같은 레이스 불일치가 없다.
final isAdminProvider = FutureProvider<bool>((ref) async {
  final info = await ref.watch(currentRoleInfoProvider.future);
  return info.managementAccess == ManagementAccess.center;
});

/// 비밀번호 재설정 딥링크 복귀 여부.
///
/// 재설정 메일 링크로 앱이 열리면 true → 라우터가 `/reset-password` 로 강제하고,
/// 새 비밀번호 저장(또는 취소)이 끝나면 [PasswordRecoveryNotifier.clear] 로 false.
/// Supabase 미설정 환경에선 스트림 구독 없이 항상 false.
class PasswordRecoveryNotifier extends Notifier<bool> {
  StreamSubscription<void>? _sub;

  @override
  bool build() {
    ref.onDispose(() => _sub?.cancel());
    if (ref.watch(isSupabaseReadyProvider)) {
      _sub = ref
          .read(authRepositoryProvider)
          .onPasswordRecovery()
          .listen((_) => state = true);
    }
    return false;
  }

  /// 비번 변경 완료/취소 후 플래그 해제 → 라우터가 정상 흐름으로 복귀.
  void clear() => state = false;
}

final passwordRecoveryProvider =
    NotifierProvider<PasswordRecoveryNotifier, bool>(
      PasswordRecoveryNotifier.new,
    );

// =====================================================================
// SignInController — 로그인 액션 + 로딩/에러 상태 관리
// =====================================================================

/// 로그인 진행 상태.
///
/// AsyncNotifier 패턴: state 자체가 `AsyncValue<void>`라서 UI에서
///   - state.isLoading → 버튼 비활성 + 인디케이터
///   - state.hasError → 에러 메시지 표시
///   - 정상 완료 → authStateProvider가 user 발행 → router redirect
/// 흐름이 자연스럽다.
class SignInController extends AutoDisposeAsyncNotifier<void> {
  @override
  Future<void> build() async {
    // 초기 상태는 "유휴" — 아무 일도 하지 않음.
  }

  /// 이메일/비밀번호 로그인 시도.
  ///
  /// 성공 시 state = AsyncData(null), 실패 시 AsyncError(AuthFailure).
  /// 호출 측은 await 후 [AsyncValue.hasError] 확인.
  Future<void> signIn({required String email, required String password}) async {
    state = const AsyncLoading();
    state = await AsyncValue.guard(() async {
      final repo = ref.read(authRepositoryProvider);
      await repo.signInWithPassword(email: email, password: password);
    });
  }

  /// 관리자·트레이너 초대는 대상 센터를 확인하고 수락한 뒤에만 가입한다.
  Future<bool> signUp({
    required String email,
    required String password,
    required String inviteCode,
    bool sensitiveAgreed = false,
    Future<bool> Function(String)? confirmStaff,
  }) async {
    if (state.isLoading) return false;
    // 가입 직후 로그인 화면이 사라져도 초대 수락과 역할 갱신까지 완료한다.
    final hold = ref.keepAlive();
    var completed = false;
    state = const AsyncLoading();
    try {
      state = await AsyncValue.guard(() async {
        final role = ref.read(roleRepositoryProvider);
        final auth = ref.read(authRepositoryProvider);
        final settings = ref.read(settingsRepositoryProvider);
        final staff = RoleRepository.isStaffCode(inviteCode);
        if (staff) {
          final center = await role.previewStaffInvite(inviteCode, email);
          if (center == null) {
            throw AuthFailure('초대 코드와 수신 이메일, 유효기간을 확인해 주세요.');
          }
          if (confirmStaff == null || !await confirmStaff(center)) return;
        } else if (!await role.verifyInviteCode(inviteCode, email)) {
          throw AuthFailure('초대 코드와 수신 이메일, 유효기간을 확인해 주세요.');
        }
        final signedUpId = await auth.signUp(email: email, password: password);
        if (signedUpId == null) {
          completed = true;
          return;
        }
        if (auth.currentUser?.id != signedUpId) {
          throw AuthFailure('로그인 계정이 변경되었습니다.');
        }

        try {
          await settings.recordConsent(
            sensitiveAgreed: staff ? null : sensitiveAgreed,
          );
          ref.invalidate(requiredDocumentsProvider);
        } on SettingsFailure {
          throw AuthFailure('동의를 저장할 수 없습니다. 계정 연결 화면에서 다시 확인해 주세요.');
        }
        if (auth.currentUser?.id != signedUpId) {
          throw AuthFailure('로그인 계정이 변경되었습니다.');
        }
        final linked = staff
            ? await role.acceptStaffInvite(inviteCode)
            : await role.claimMemberProfile(inviteCode);
        if (linked == null) {
          throw AuthFailure('가입한 계정으로 로그인 후 초대 코드를 다시 확인해 주세요.');
        }
        ref.invalidate(accountCheckProvider);
        ref.invalidate(currentRoleInfoProvider);
        completed = true;
      });
      return completed;
    } finally {
      hold.close();
    }
  }

  /// 소셜 로그인 시작 (카카오/구글/애플).
  ///
  /// 브라우저를 *여는 것*까지만 로딩으로 잡는다. 세션 생성은 딥링크 복귀 후
  /// authStateProvider 스트림이 처리 → 라우터 redirect(신규 사용자는 /member/claim).
  /// 그래서 여기서 성공 = "브라우저 열림"이지 "로그인 완료"가 아니다.
  Future<void> signInWithProvider(OAuthProvider provider) async {
    state = const AsyncLoading();
    state = await AsyncValue.guard(() async {
      await ref.read(authRepositoryProvider).signInWithOAuth(provider);
    });
  }

  /// 비밀번호 재설정 메일 발송 (이메일 가입자).
  Future<void> sendPasswordReset(String email) async {
    state = const AsyncLoading();
    state = await AsyncValue.guard(() async {
      await ref.read(authRepositoryProvider).sendPasswordReset(email);
    });
  }

  /// 로그아웃.
  Future<void> signOut() async {
    state = const AsyncLoading();
    state = await AsyncValue.guard(() async {
      await ref.read(authRepositoryProvider).signOut();
    });
  }
}

/// 로그인 컨트롤러 provider.
/// AutoDispose — 로그인 화면 벗어나면 상태 폐기 (다시 들어왔을 때 깨끗한 상태).
final signInControllerProvider =
    AutoDisposeAsyncNotifierProvider<SignInController, void>(
      SignInController.new,
    );
