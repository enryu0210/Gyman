import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../domain/booking_hours.dart';
import '../../../domain/models/enums.dart';
import '../../auth/auth_providers.dart';
import 'working_hours_repository.dart';

/// 토큰만 갱신될 때는 작성 중인 근무표를 유지하고, 계정이 바뀌면 이전 판정을 버린다.
final activeTrainerIdProvider = Provider<String?>((ref) {
  final user = ref.watch(authStateProvider).valueOrNull;
  final info = ref.watch(currentRoleInfoProvider).valueOrNull;
  if (info?.role != UserRole.trainer || info?.resolvedForUserId != user?.id) {
    return null;
  }
  return user?.id;
});

final trainerHoursSetupProvider =
    AsyncNotifierProvider<TrainerHoursSetup, bool>(TrainerHoursSetup.new);

/// 로그인 동안에는 등록 여부만 보관한다. 설정에서 편집할 근무표는 열 때마다 새로 읽는다.
class TrainerHoursSetup extends AsyncNotifier<bool> {
  @override
  FutureOr<bool> build() {
    if (ref.watch(activeTrainerIdProvider) == null) return false;
    // 모든 요일을 휴무로 저장한 주도 등록된 주다. 조회 오류는 미등록과 구분한다.
    return ref
        .watch(workingHoursRepositoryProvider)
        .loadWeek()
        .then((week) => week != null);
  }

  Future<void> save(String trainerId, List<WorkingHours?> week) async {
    if (ref.read(activeTrainerIdProvider) != trainerId) {
      throw StateError('근무표를 작성한 계정이 변경되었습니다.');
    }
    await ref.read(workingHoursRepositoryProvider).saveWeek(week);
    // 저장 응답보다 로그아웃이 먼저 도착해도 다음 계정의 첫 설정을 건너뛰지 않는다.
    if (ref.read(activeTrainerIdProvider) == trainerId) {
      state = const AsyncData(true);
    }
  }
}
