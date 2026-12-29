import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/supabase/supabase_client.dart';
import 'exercise_history.dart';

class ExerciseReviewSheet extends ConsumerStatefulWidget {
  const ExerciseReviewSheet({
    super.key,
    required this.video,
    required this.exercise,
    required this.time,
    required this.measured,
  });
  final String video, exercise;
  final int time;
  final num? measured;
  @override
  ConsumerState<ExerciseReviewSheet> createState() => _ReviewState();
}

class _ReviewState extends ConsumerState<ExerciseReviewSheet> {
  final lower = TextEditingController(), upper = TextEditingController();
  final correction = TextEditingController();
  num? get corrected => ExerciseGoal.parse(
    correction.text,
    correction.text,
    widget.exercise,
  )?.low;
  bool get invalid => correction.text.trim().isNotEmpty && corrected == null;
  List<ExerciseRow> history = [];
  bool busy = true, loaded = false;
  String? verdict, error;
  ExerciseGoal? get goal =>
      ExerciseGoal.parse(lower.text, upper.text, widget.exercise);
  String get unit => ['front', 'side'].contains(widget.exercise) ? '%' : '°';

  @override
  void initState() {
    super.initState();
    load();
  }

  @override
  void dispose() {
    lower.dispose();
    upper.dispose();
    correction.dispose();
    super.dispose();
  }

  Future<void> load() async {
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final rows = await ref
          .read(supabaseClientProvider)
          .rpc(
            'exercise_history',
            params: {'p_video': widget.video, 'p_exercise': widget.exercise},
          );
      if (!mounted) return;
      history = List<ExerciseRow>.from(rows);
      if (history.isNotEmpty) {
        lower.text = history.first['lower_bound'].toString();
        upper.text = history.first['upper_bound'].toString();
      }
      loaded = true;
    } catch (_) {
      error = '검토 이력을 읽지 못했어요. 권한과 연결을 확인해 주세요.';
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> save() async {
    final range = goal;
    if (invalid || busy || !loaded || range == null || verdict == null) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      // 자동 측정과 최종 판단을 나눠 보관한다. 영상이나 회원용 설명은 복사하지 않는다.
      await ref.read(supabaseClientProvider).from('exercise_reviews').insert({
        'video_id': widget.video,
        'exercise': widget.exercise,
        't_ms': widget.time,
        'measured': widget.measured,
        'corrected': corrected,
        'lower_bound': range.low,
        'upper_bound': range.high,
        'verdict': verdict,
      });
      if (mounted) {
        Navigator.pop(context);
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('비공개 평가를 저장했어요.')));
      }
    } catch (_) {
      if (!mounted) return;
      setState(() {
        busy = false;
        error = '저장하지 못했어요. 회원 동의와 담당 권한, 연결을 확인해 주세요.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final range = goal;
    final value = widget.measured;
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                '회원별 평가 · 트레이너 전용',
                style: Theme.of(context).textTheme.titleLarge,
              ),
              Text(
                '${metrics[widget.exercise]} · ${value == null ? "측정 보류" : "$value$unit"}',
              ),
              const Text(
                '회원의 체형과 확인한 가동범위에 맞춰 목표를 정하세요. 다음 검토에는 최근 저장한 범위를 불러와요.',
              ),
              if (busy) const LinearProgressIndicator(),
              if (error != null) Text(error!),
              if (!loaded && !busy)
                TextButton(onPressed: load, child: const Text('다시 불러오기')),
              if (loaded) ...[
                Row(
                  children: [
                    for (final c in [lower, upper])
                      Expanded(
                        child: TextField(
                          enabled: !busy,
                          controller: c,
                          keyboardType: const TextInputType.numberWithOptions(
                            signed: true,
                            decimal: true,
                          ),
                          decoration: InputDecoration(
                            labelText: c == lower ? '최솟값' : '최댓값',
                            suffixText: unit,
                          ),
                          onChanged: (_) => setState(() => verdict = null),
                        ),
                      ),
                  ],
                ),
                if (range == null)
                  Text(
                    unit == '%'
                        ? '−500~500 사이에서 작은 값부터 입력하세요.'
                        : '0~180 사이에서 작은 값부터 입력하세요.',
                  )
                else ...[
                  Text('개인 기준 자동 판정 · ${verdicts[range.assess(value)]}'),
                  TextField(
                    controller: correction,
                    enabled: !busy,
                    keyboardType: const TextInputType.numberWithOptions(
                      signed: true,
                      decimal: true,
                    ),
                    decoration: InputDecoration(
                      labelText: '코치 실측값 (선택)',
                      suffixText: unit,
                      errorText: invalid ? '측정값 범위를 확인하세요.' : null,
                    ),
                    onChanged: (_) => setState(() => verdict = null),
                  ),
                  const Text('트레이너 최종 판정'),
                  Wrap(
                    spacing: 6,
                    children: [
                      for (final item in verdicts.entries)
                        ChoiceChip(
                          label: Text(item.value),
                          selected: verdict == item.key,
                          onSelected: busy
                              ? null
                              : (_) => setState(() => verdict = item.key),
                        ),
                    ],
                  ),
                  FilledButton(
                    onPressed: invalid || busy || verdict == null ? null : save,
                    child: const Text('비공개 평가 저장'),
                  ),
                  _HistoryGraph(
                    rows: chartRows(history),
                    goal: range,
                    unit: unit,
                    value: corrected ?? value,
                  ),
                ],
                if (history.isNotEmpty)
                  ExpansionTile(
                    title: const Text('최근 평가와 수정 내역'),
                    children: [
                      for (final r in history.take(20))
                        ListTile(
                          title: Text(
                            '${_date(r["reviewed"])} · ${r["t_ms"] / 1000}초 · ${r["measured"] ?? "미측정"}',
                          ),
                          subtitle: Text(
                            '코치 실측 ${r["corrected"] ?? "없음"} · 기준 ${r["lower_bound"]}~${r["upper_bound"]}$unit · 자동 ${verdicts[ExerciseGoal(r["lower_bound"], r["upper_bound"]).assess(r["measured"])]} → 코치 ${verdicts[r["verdict"]]}',
                          ),
                        ),
                    ],
                  ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

String _date(String text) =>
    DateTime.parse(text).toLocal().toString().substring(0, 10);

class _HistoryGraph extends StatelessWidget {
  const _HistoryGraph({
    required this.rows,
    required this.goal,
    required this.unit,
    required this.value,
  });
  final List<ExerciseRow> rows;
  final ExerciseGoal goal;
  final String unit;
  final num? value;
  @override
  Widget build(BuildContext context) {
    if (rows.isEmpty) return const Text('비교할 측정 기록이 없어요. 첫 평가를 저장해 보세요.');
    // 목표가 바뀌어도 동일한 기준으로 과거의 이탈 폭을 다시 계산한다.
    final points = [
      for (final r in rows)
        (
          label: _date(r['filmed']),
          raw: (r['corrected'] ?? r['measured']) as num,
        ),
      if (value != null) (label: '선택 장면', raw: value!),
    ];
    final max = points
        .map((p) => goal.distance(p.raw))
        .fold<num>(1, (a, b) => a > b ? a : b);
    final suffix = unit == '%' ? '%p' : unit;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('현재 목표에서 벗어난 정도 · 짧을수록 가까워요'),
        const Text('업로드 날짜순 · 영상별 마지막 평가 · 실측 우선 · 보류 제외'),
        for (final point in points) ...[
          Text(
            '${point.label}  ${point.raw}$unit · 이탈 ${goal.distance(point.raw).toStringAsFixed(1)}$suffix',
          ),
          LinearProgressIndicator(
            value: goal.distance(point.raw) / max,
            minHeight: 8,
          ),
          const SizedBox(height: 6),
        ],
      ],
    );
  }
}
