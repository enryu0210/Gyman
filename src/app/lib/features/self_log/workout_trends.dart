import 'package:flutter/material.dart';
import '../../domain/models/self_workout_log.dart';
import 'workout_stats.dart';
import 'workout_feedback.dart';

class SetRows extends StatelessWidget {
  const SetRows(this.rows, {super.key});
  final List<Map<String, dynamic>> rows;
  @override
  Widget build(BuildContext context) => ExpansionTile(
    title: Text('${rows.length}세트 상세'),
    children: [
      for (final (index, row) in rows.indexed)
        ListTile(
          title: Text(
            '${index + 1}. ${metrics[row["exercise"]]} · ${row["center"] ?? "측정 보류"}',
          ),
          subtitle: Text(
            '후보 ${row["events"]} · 측정 ${row["measured"]} · 확인 표시 ${row["flags"]} · 수동 ${row["manual"]}',
          ),
        ),
    ],
  );
}

class WorkoutTrends extends StatefulWidget {
  const WorkoutTrends(this.logs, {super.key});
  final List<SelfWorkoutLog> logs;
  @override
  State<WorkoutTrends> createState() => _TrendsState();
}

class _TrendsState extends State<WorkoutTrends> {
  bool monthly = false;
  @override
  Widget build(BuildContext context) {
    final kinds = widget.logs
        .expand((log) => log.sets)
        .map((row) => row['exercise'])
        .whereType<String>()
        .toSet();
    if (kinds.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SwitchListTile(
          title: Text(monthly ? '월간 자세 변화' : '주간 자세 변화'),
          subtitle: const Text('월간 보기'),
          value: monthly,
          onChanged: (value) => setState(() => monthly = value),
        ),
        const Text(
          '최근 6주(월요일 시작) 또는 6개월의 세트 중앙값을 비교해요. 확인 표시가 줄어도 자세 개선을 뜻하지는 않아요.',
        ),
        for (final kind in kinds)
          ExpansionTile(
            title: Text(metrics[kind] ?? kind),
            subtitle: Text(workoutFeedback(widget.logs, kind)),
            children: _history(
              periods(widget.logs, kind, DateTime.now(), monthly),
            ),
          ),
      ],
    );
  }

  List<Widget> _history(List<WorkoutPeriod> list) => [
    for (final (i, p) in list.indexed)
      ListTile(
        title: Text(
          '${p.start.toIso8601String().substring(0, monthly ? 7 : 10)} · ${p.count == 0 ? "기록 없음" : p.median?.toStringAsFixed(1) ?? "측정 보류"}',
        ),
        subtitle: p.count == 0
            ? null
            : Text(
                '${p.count}세트 · 측정 ${p.measured} · 확인 표시 ${p.flags} · 수동 ${p.manual}${_change(p.median, i + 1 < list.length ? list[i + 1].median : null)}',
              ),
      ),
  ];
  // 중간에 기록이 비면 바로 전 기간과 비교할 수 없다.
  String _change(double? value, double? prior) {
    if (value == null || prior == null) return '';
    final diff = value - prior;
    return '\n${monthly ? "전월" : "전주"} 대비 ${diff > 0 ? "+" : ""}${diff.toStringAsFixed(1)}';
  }
}
