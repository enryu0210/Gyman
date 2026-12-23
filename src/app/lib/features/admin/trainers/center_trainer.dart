import '../../../domain/booking_hours.dart';

class CenterTrainer {
  final String id;
  final String name;
  final String? phone;
  final bool paused;
  final bool isManager;
  final int activeMembers;
  final int openSessions;
  final List<WorkingHours?>? week;

  CenterTrainer.fromJson(Map<String, dynamic> row)
    : id = row['id'] as String,
      name = row['name'] as String,
      phone = row['phone'] as String?,
      paused = row['paused'] as bool,
      isManager = row['is_manager'] as bool,
      activeMembers = row['active_members'] as int,
      openSessions = row['open_sessions'] as int,
      week = parseWorkingWeek(
        List<Map<String, dynamic>>.from(row['hours'] as List),
      );

  // 안내는 미리 보여 주되 실제 변경 직전에 서버가 다시 검사한다.
  String? get pauseBlock {
    if (isManager) return '관리자를 겸하는 트레이너는 활동을 중지할 수 없습니다.';
    if (activeMembers > 0 || openSessions > 0) {
      return '유효한 계약과 승인 대기·예정 수업을 정리한 뒤 활동을 중지할 수 있습니다.';
    }
    return null;
  }

  String get hoursSummary {
    final days = week?.whereType<WorkingHours>().length;
    if (days == null) return '근무 시간 미등록';
    return days == 0 ? '전일 휴무' : '주 $days일 근무';
  }

  bool matches(String query) {
    final text = query.trim().toLowerCase();
    final digits = text.replaceAll(RegExp(r'[^0-9]'), '');
    return name.toLowerCase().contains(text) ||
        (digits.isNotEmpty &&
            (phone ?? '').replaceAll(RegExp(r'[^0-9]'), '').contains(digits));
  }
}

class TrainerRoster {
  final String centerName;
  final List<CenterTrainer> trainers;

  TrainerRoster.fromJson(Map<String, dynamic> row)
    : centerName = row['center_name'] as String,
      trainers = [
        for (final t in row['trainers'] as List) CenterTrainer.fromJson(t),
      ];
}
