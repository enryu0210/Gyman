import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/supabase/supabase_client.dart';
import '../../../domain/booking_hours.dart';
import '../../auth/auth_providers.dart';

final workingHoursRepositoryProvider = Provider<WorkingHoursRepository>(
  (ref) => WorkingHoursRepository(
    ref.watch(supabaseClientProvider),
    ref.watch(authStateProvider.select((user) => user.valueOrNull?.id)),
  ),
);

// 다시 열 때 다른 기기에서 저장한 근무표도 반영한다.
final workingWeekProvider = FutureProvider.autoDispose(
  (ref) => ref.watch(workingHoursRepositoryProvider).loadWeek(),
);

class WorkingHoursRepository {
  WorkingHoursRepository(this._client, this._ownerId);
  final SupabaseClient _client;
  final String? _ownerId;

  String get _trainerId {
    final id = _client.auth.currentUser?.id;
    // 인증 스트림이 계정 변경을 반영하기 전에는 이전 계정의 초안을 저장하지 않는다.
    if (id == null || id != _ownerId) {
      throw StateError('로그인 후 근무 시간을 설정해 주세요.');
    }
    return id;
  }

  /// 주 전체가 null이면 미등록, 개별 요일이 null이면 해당 요일은 휴무다.
  Future<List<WorkingHours?>?> loadWeek() async {
    final rows = await _client
        .from('trainer_working_hours')
        .select('weekday, start_minute, end_minute')
        .eq('trainer_id', _trainerId);
    if (rows.isEmpty) return null;
    final week = List<WorkingHours?>.filled(7, null);
    for (final row in rows) {
      if (row['start_minute'] == null) continue;
      week[(row['weekday'] as int) - 1] = WorkingHours(
        row['start_minute'] as int,
        row['end_minute'] as int,
      );
    }
    return week;
  }

  /// 7일을 한 요청에 저장해 중간 실패로 일부 요일만 바뀌는 일을 막는다.
  Future<void> saveWeek(List<WorkingHours?> week) async {
    if (week.length != 7) throw ArgumentError('일주일의 근무 시간이 필요합니다.');
    final trainerId = _trainerId;
    await _client.from('trainer_working_hours').upsert([
      for (final (index, hours) in week.indexed)
        {
          'trainer_id': trainerId,
          'weekday': index + 1,
          'start_minute': hours?.start,
          'end_minute': hours?.end,
        },
    ], onConflict: 'trainer_id,weekday');
  }
}
