/// 사용자 역할 판정 repository.
///
/// **판정 로직:**
///   활성 프로필 중 트레이너, 관리자, 회원 순으로 주 역할을 정한다.
///   관리 센터와 서비스 운영 권한은 주 역할에 관계없이 관리자 프로필에서 확인한다.
///   활성 프로필이 없으면 null (계정만 있고 프로필 미생성 상태)
///
/// **왜 클라이언트에서 판정하나:**
///   - DB `current_user_role()` 함수와 동일 로직을 RPC로 호출할 수도 있지만,
///     라운드트립 1회로 충분하고 RLS가 본인 row만 보여주므로 안전
///
/// **RLS 의존성:**
///   trainer_profiles의 `trainer_self_rw` 정책이 본인 row만 노출하므로
///   `SELECT user_id ... WHERE user_id = auth.uid()` 가 0행 또는 1행을 반환한다.
///   따라서 maybeSingle 사용으로 충분.
///
/// 참고: 0029의 current_user_role()과 0046의 센터별 접근 정책.
library;

import 'package:supabase_flutter/supabase_flutter.dart';

import '../../domain/models/enums.dart';

class RoleRepository {
  final SupabaseClient _client;

  RoleRepository(this._client);

  /// 현재 로그인 사용자의 역할 + 관리자 겸직 여부를 **한 번에** 판정한다.
  ///
  /// **왜 한 호출로 묶었나(레이스 수정):**
  ///   예전엔 역할(getCurrentUserRole)과 겸직(hasAdminProfile)이 별도 provider·별도
  ///   쿼리였다. 콜드 스타트 직후 로그인 시 JWT 가 REST 클라이언트에 붙는 찰나에
  ///   두 쿼리가 갈리면, trainer 쿼리는 성공(역할 판정 OK)하는데 admin 쿼리는 빈손
  ///   (isAdmin=false)으로 캐시돼 "관리자 대시보드 메뉴가 안 뜨다가 재로그인하면 뜸"
  ///   현상이 났다. 세 프로필을 한 번에 조회하면 동일 인증 컨텍스트에서 결정돼
  ///   "trainer 인데 admin 아님" 같은 불일치가 구조적으로 사라진다.
  ///
  /// 반환 [UserRoleInfo]:
  ///   - role   : 우선순위 trainer > admin > member (0029 DB current_user_role 과 동일)
  ///   - isAdmin: admin_profiles 보유 여부(겸직 포함). 메뉴 노출/라우터 허용 판정용.
  ///
  /// RLS(*_self_rw / admin_self_read)가 본인 row 만 노출 → 각 maybeSingle 로 충분.
  ///
  /// **콜드 스타트 첫 로그인 레이스 방어(재시도):**
  ///   로그인 직후 세션 JWT 가 REST 클라이언트 헤더에 붙기 *전에* RLS 프로필
  ///   쿼리가 나가면, 본인 row 가 0행으로 잡혀 role=null(미연결)로 오판된다.
  ///   그러면 라우터가 기존 회원/트레이너를 초대코드 화면(/member/claim)으로
  ///   보내버린다(재로그인하면 그제야 정상 — 실제 버그였다).
  ///   → 프로필이 **하나도** 안 잡히면 짧게 재시도한다([resolveRoleWithRetry]).
  ///     하나라도 잡히면 즉시 확정. 진짜 미연결 신규 계정은 몇 번을 재시도해도
  ///     계속 0행이라 결국 [UserRoleInfo.none] 을 반환해 초대코드 화면으로 간다.
  Future<UserRoleInfo> getRoleInfo() async {
    final userId = _client.auth.currentUser?.id;
    if (userId == null) return UserRoleInfo.none;
    // 결과에 "어떤 user 를 대상으로 확정했는지"(forUser)를 태그한다. 라우터가
    // 로그인 직후 *이전(로그아웃) 값* 으로 초대코드에 튕기는 걸 막는 staleness
    // 가드에 이 값을 쓴다(app_router computeAuthRedirect).
    final info = await resolveRoleWithRetry(
      fetch: () => _fetchRoleInfoOnce(userId),
      // 실기기 콜드스타트는 토큰 부착이 늦을 수 있어 3→5 로 여유(시도 사이 백오프).
      maxAttempts: 5,
    );
    // 중지된 직원과 아직 초대를 받지 않은 계정은 프로필 조회 결과가 같다.
    if (info.role == null &&
        _client.auth.currentUser?.id == userId &&
        await trainerPaused() == true) {
      return UserRoleInfo(
        role: null,
        isAdmin: false,
        isTrainerPaused: true,
        resolvedForUserId: userId,
      );
    }
    return info.forUser(userId);
  }

  // 조회 실패를 재개로 해석하지 않는다. 실제 데이터 접근은 서버 정책이 검사한다.
  Future<bool?> trainerPaused() async {
    try {
      return await _client.rpc('is_my_trainer_paused') as bool;
    } catch (_) {
      return null;
    }
  }

  /// 프로필 3종 존재 여부를 **한 번** 동시 조회해 역할로 환산(재시도 1회분).
  Future<UserRoleInfo> _fetchRoleInfoOnce(String userId) async {
    try {
      // 세 프로필 존재 여부를 동시에 조회 — 같은 시점/같은 JWT 로 일관 판정.
      final results = await Future.wait<Map<String, dynamic>?>([
        _profile('trainer_profiles', userId),
        _profile(
          'admin_profiles',
          userId,
          fields: 'center_id,is_service_operator',
        ),
        _profile('member_profiles', userId),
      ]);
      final hasTrainer = results[0] != null;
      final admin = results[1];
      final isAdmin = admin != null;
      final hasMember = results[2] != null;

      // 우선순위: trainer > admin > member (한 사람이 여러 프로필이면 상위 역할).
      final role = hasTrainer
          ? UserRole.trainer
          : isAdmin
          ? UserRole.admin
          : hasMember
          ? UserRole.member
          : null;

      return UserRoleInfo(
        role: role,
        isAdmin: isAdmin,
        adminCenterId: admin?['center_id'] as String?,
        // DB와 동일하게 다른 업무 프로필이 활성화된 계정의 운영 권한은 중단한다.
        isServiceOperator:
            admin?['is_service_operator'] == true && !hasTrainer && !hasMember,
      );
    } catch (_) {
      // 토큰 부착 직전의 *일시적* 401/네트워크 오류를 "영구 미연결"로 오판하지
      // 않도록 none 으로 흡수 → resolveRoleWithRetry 가 다음 시도로 넘어간다.
      // (원래 코드는 여기서 throw 돼 재시도 없이 초대코드로 튕겼다 — 회귀 원인 중 하나.)
      return UserRoleInfo.none;
    }
  }

  /// 해제된 관리자도 본인 프로필 행은 읽을 수 있으므로 활성 여부까지 확인한다.
  Future<Map<String, dynamic>?> _profile(
    String table,
    String userId, {
    String fields = 'user_id',
  }) async {
    return _client
        .from(table)
        .select(fields)
        .eq('user_id', userId)
        .isFilter('deleted_at', null)
        .maybeSingle();
  }

  // 회원 코드와 직원 코드를 구분하되 권한 판단은 항상 DB가 담당한다.
  static bool isAdminCode(String code) =>
      code.trim().toUpperCase().startsWith('ADM-');

  static bool isTrainerCode(String code) =>
      code.trim().toUpperCase().startsWith('TRN-');

  static bool isStaffCode(String code) =>
      isAdminCode(code) || isTrainerCode(code);

  Future<String?> previewStaffInvite(String code, String email) async {
    final result = await _client.rpc(
      isTrainerCode(code)
          ? 'preview_center_trainer_invite'
          : 'preview_center_admin_invite',
      params: {'p_code': code.trim(), 'p_email': email.trim()},
    );
    return result as String?;
  }

  Future<String?> acceptStaffInvite(String code) async {
    // 대상 이메일과 센터, 역할은 로그인 세션과 초대 기록에서만 읽는다.
    final result = await _client.rpc(
      isTrainerCode(code)
          ? 'accept_center_trainer_invite'
          : 'accept_center_admin_invite',
      params: {'p_code': code.trim()},
    );
    return result as String?;
  }

  /// 가입 전 초대 코드 유효성 검증 (미사용 코드가 존재하는가).
  ///
  /// `verify_invite_code` RPC(0020) 호출 — anon 도 호출 가능(로그인 전).
  /// 유효한 코드 없이 계정이 만들어지지 않게, 회원가입 직전에 먼저 확인한다.
  Future<bool> verifyInviteCode(String code) async {
    final result = await _client.rpc(
      'verify_invite_code',
      params: {'p_code': code.trim()},
    );
    return result == true;
  }

  /// 초대 코드로 현재 로그인 계정에 회원 프로필을 연결.
  ///
  /// DB의 SECURITY DEFINER 함수 `claim_member_profile` 를 호출(0019).
  /// 반환: 연결된 member_profiles.id, 코드가 틀리거나 이미 사용된 경우 null.
  ///
  /// 가입 직후 회원은 아직 어떤 프로필과도 연결돼 있지 않아 RLS로 직접 UPDATE 할 수
  /// 없으므로, 좁게 제한된 RPC 로만 연결한다.
  Future<String?> claimMemberProfile(String code) async {
    final result = await _client.rpc(
      'claim_member_profile',
      params: {'p_code': code.trim()},
    );
    // rpc 는 스칼라(uuid 문자열) 또는 null 을 반환.
    return result as String?;
  }
}

/// 역할 판정 재시도 기본 대기 — 시도가 거듭될수록 조금씩 늘린다(150·300ms…).
/// 콜드 스타트 토큰-부착 창(대개 수십~수백 ms)을 넘기기 위한 짧은 백오프.
Future<void> _defaultRoleRetryDelay(int attempt) =>
    Future<void>.delayed(Duration(milliseconds: 150 * (attempt + 1)));

/// 콜드 스타트 토큰-부착 레이스 방어 재시도 오케스트레이션(순수 로직 — 단위 테스트 대상).
///
/// [fetch] 는 프로필 조회 1회분으로 [UserRoleInfo] 를 돌려준다.
///   - `role != null` (프로필 하나라도 있음) → 즉시 그 결과 확정 반환.
///   - `role == null` (전부 0행) → 레이스일 수 있으니 [delay] 후 재시도.
///   - [maxAttempts] 회까지 모두 0행이면 → 진짜 미연결로 보고 마지막 결과(none) 반환.
///
/// [delay] 를 주입 가능하게 둬(테스트에선 no-op), 실제 대기 없이 재시도 흐름을 검증한다.
Future<UserRoleInfo> resolveRoleWithRetry({
  required Future<UserRoleInfo> Function() fetch,
  int maxAttempts = 3,
  Future<void> Function(int attempt) delay = _defaultRoleRetryDelay,
}) async {
  var info = UserRoleInfo.none;
  for (var attempt = 0; attempt < maxAttempts; attempt++) {
    info = await fetch();
    // 프로필이 하나라도 잡히면(role 확정) 즉시 반환 — 재시도 불필요.
    if (info.role != null) return info;
    // 전부 0행 — 마지막 시도가 아니면 짧게 기다렸다 재시도.
    if (attempt < maxAttempts - 1) await delay(attempt);
  }
  return info;
}

/// 역할 판정 결과 — 주 역할 + 관리자 겸직 여부를 한 묶음으로.
///
/// 역할과 겸직을 한 호출에서 같이 돌려줘, 둘을 쓰는 provider 들이 동일 소스에서
/// 일관된 값을 받게 한다(콜드 스타트 레이스 방지 — [RoleRepository.getRoleInfo]).
class UserRoleInfo {
  /// 우선순위로 정해진 단일 주 역할. 프로필 미생성이면 null.
  final UserRole? role;

  /// admin_profiles 보유 여부(겸직 포함). role 이 trainer 여도 true 일 수 있다.
  final bool isAdmin;
  // 겸직자의 수업 센터와 관리 센터가 다를 수 있어 관리자 프로필에서만 읽는다.
  final String? adminCenterId;
  final bool isServiceOperator;
  final bool isTrainerPaused;

  /// 운영자는 센터가 없는 전용 계정이어야 한다. 설정이 모호하면 양쪽 모두 닫는다.
  ManagementAccess get managementAccess {
    if (!isAdmin) return ManagementAccess.none;
    if (isServiceOperator) {
      return role == UserRole.admin && adminCenterId == null
          ? ManagementAccess.service
          : ManagementAccess.none;
    }
    if ((role == UserRole.admin || role == UserRole.trainer) &&
        adminCenterId != null) {
      return ManagementAccess.center;
    }
    return ManagementAccess.none;
  }

  /// 이 판정이 **어떤 user 를 대상으로 확정됐는지**. null = 아직 특정 사용자에
  /// 대해 확정 안 된 기본값(미로그인 또는 로그인 직후 이전 값).
  ///
  /// 라우터가 로그인 직후 "이전(로그아웃) role=null" 을 보고 초대코드로 튕기는 걸
  /// 막는 데 쓴다 — 이 값이 현재 로그인 사용자 id 와 다르면 판정이 아직 안 따라온
  /// 것이므로 redirect 를 보류한다(app_router computeAuthRedirect staleness 가드).
  final String? resolvedForUserId;

  const UserRoleInfo({
    required this.role,
    required this.isAdmin,
    this.adminCenterId,
    this.isServiceOperator = false,
    this.isTrainerPaused = false,
    this.resolvedForUserId,
  });

  /// 미로그인/미설정 기본값(아직 어떤 사용자에 대해서도 확정 안 됨).
  static const none = UserRoleInfo(
    role: null,
    isAdmin: false,
    resolvedForUserId: null,
  );

  /// 이 판정이 [userId] 사용자를 대상으로 확정됐음을 태그한 사본.
  UserRoleInfo forUser(String userId) => UserRoleInfo(
    role: role,
    isAdmin: isAdmin,
    adminCenterId: adminCenterId,
    isServiceOperator: isServiceOperator,
    isTrainerPaused: isTrainerPaused,
    resolvedForUserId: userId,
  );
}
