import '../../../domain/models/enums.dart';
import '../../../domain/models/session_record.dart';
import '../../../domain/session_time.dart';
import 'session_repository.dart';

/// 과거 기록을 수정할 때 그 이후의 수업이나 현재 편집 중인 수업을 비교 대상으로 삼지 않는다.
SessionWithRecord? previousWorkout(
  List<SessionWithRecord> history, {
  required DateTime before,
  required String? editingId,
}) {
  SessionWithRecord? latest;
  for (final row in history) {
    final session = row.session;
    if (session.id == editingId ||
        session.status != SessionStatus.done ||
        row.record?.exercises.isNotEmpty != true) {
      continue;
    }
    final at = sessionTime(session.scheduledAt);
    if (!at.isBefore(sessionTime(before))) continue;
    if (latest == null || at.isAfter(sessionTime(latest.session.scheduledAt))) {
      latest = row;
    }
  }
  return latest;
}

/// 종목 ID가 없으므로 양쪽에서 이름이 한 번씩 정확히 일치할 때만 세트 순서로 비교한다.
List<ExerciseSet> previousSets({
  required List<Exercise> previous,
  required Iterable<String> currentNames,
  required String name,
}) {
  final target = name.trim();
  if (target.isEmpty ||
      currentNames.where((n) => n.trim() == target).length != 1) {
    return const [];
  }
  final matches = previous.where((e) => e.name.trim() == target);
  return matches.length == 1 ? matches.single.sets : const [];
}
