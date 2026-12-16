part of 'session_log_screen.dart';

// 종목 1개 폼 상태 — TextEditingController 보관 + dispose 위해 객체화
// =====================================================================

class _ExerciseDraft {
  /// Widget key 안정성을 위한 고유 식별자. setState 후에도 카드가 같은 entity 로 인식됨.
  final int key;
  final TextEditingController nameCtrl;
  final List<_SetDraft> sets;

  _ExerciseDraft._({
    required this.key,
    required this.nameCtrl,
    required this.sets,
  });

  factory _ExerciseDraft.empty() {
    final k = _nextKey();
    return _ExerciseDraft._(
      key: k,
      nameCtrl: TextEditingController(),
      sets: [_SetDraft.empty()],
    );
  }

  /// 이름만 미리 채운 빈 세트 1개짜리 카드 — 즐겨찾기 칩 탭 진입점.
  factory _ExerciseDraft.fromName(String name) {
    return _ExerciseDraft._(
      key: _nextKey(),
      nameCtrl: TextEditingController(text: name),
      sets: [_SetDraft.empty()],
    );
  }

  factory _ExerciseDraft.fromExercise(Exercise e) {
    return _ExerciseDraft._(
      key: _nextKey(),
      nameCtrl: TextEditingController(text: e.name),
      sets: e.sets.isEmpty
          ? [_SetDraft.empty()]
          : e.sets.map((s) => _SetDraft.fromSet(s)).toList(),
    );
  }

  static int _keyCounter = 0;
  static int _nextKey() => ++_keyCounter;

  /// 입력 검증 후 Exercise 반환. 이름이 비어 있으면 null (저장 시 자동 제거).
  Exercise? toExercise() {
    final name = nameCtrl.text.trim();
    if (name.isEmpty) return null;
    final builtSets = <ExerciseSet>[];
    for (final s in sets) {
      final set = s.toSet();
      if (set != null) builtSets.add(set);
    }
    return Exercise(name: name, sets: builtSets);
  }

  void dispose() {
    nameCtrl.dispose();
    for (final s in sets) {
      s.dispose();
    }
  }
}

class _SetDraft {
  final int key;
  final TextEditingController weightCtrl;
  final TextEditingController repsCtrl;

  _SetDraft._({
    required this.key,
    required this.weightCtrl,
    required this.repsCtrl,
  });

  factory _SetDraft.empty() => _SetDraft._(
    key: _nextKey(),
    weightCtrl: TextEditingController(),
    repsCtrl: TextEditingController(),
  );

  factory _SetDraft.fromSet(ExerciseSet s) => _SetDraft._(
    key: _nextKey(),
    weightCtrl: TextEditingController(text: s.weight.toString()),
    repsCtrl: TextEditingController(text: s.reps.toString()),
  );

  static int _keyCounter = 0;
  static int _nextKey() => ++_keyCounter;

  /// 둘 다 비어 있으면 null (저장 시 자동 제거). 한 쪽만 비면 0 으로 채운다.
  ExerciseSet? toSet() {
    final w = weightCtrl.text.trim();
    final r = repsCtrl.text.trim();
    if (w.isEmpty && r.isEmpty) return null;
    return ExerciseSet(
      weight: int.tryParse(w) ?? 0,
      reps: int.tryParse(r) ?? 0,
    );
  }

  void dispose() {
    weightCtrl.dispose();
    repsCtrl.dispose();
  }
}

// =====================================================================
class _ExerciseCard extends StatelessWidget {
  const _ExerciseCard({
    super.key,
    required this.draft,
    required this.names,
    required this.previous,
    required this.enabled,
    required this.onRemove,
    required this.onChanged,
  });

  final _ExerciseDraft draft;
  final List<TextEditingController> names;
  final List<Exercise> previous;
  final bool enabled;
  final VoidCallback onRemove;

  /// 세트 추가/삭제 시 부모 setState 트리거용. 텍스트 변경은 controller 가 알아서.
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 8, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: draft.nameCtrl,
                    enabled: enabled,
                    textInputAction: TextInputAction.next,
                    decoration: const InputDecoration(
                      hintText: '종목명 (예: 스쿼트)',
                      border: InputBorder.none,
                    ),
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                ),
                IconButton(
                  tooltip: '종목 삭제',
                  onPressed: enabled ? onRemove : null,
                  icon: const Icon(Icons.close, size: 20),
                ),
              ],
            ),
            const Divider(height: 1),
            const SizedBox(height: 8),
            // 이름으로 비교 대상을 바꿀 때 입력 필드의 컨트롤러와 포커스는 그대로 둔다.
            ListenableBuilder(
              listenable: Listenable.merge(names),
              builder: (context, _) {
                final sets = previousSets(
                  previous: previous,
                  currentNames: names.map((c) => c.text),
                  name: draft.nameCtrl.text,
                );
                return Column(
                  children: [
                    for (var i = 0; i < draft.sets.length; i++)
                      Padding(
                        key: ValueKey(draft.sets[i].key),
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        child: _SetRow(
                          index: i + 1,
                          set: draft.sets[i],
                          previous: sets.elementAtOrNull(i),
                          enabled: enabled,
                          onRemove: draft.sets.length > 1
                              ? () {
                                  draft.sets.removeAt(i).dispose();
                                  onChanged();
                                }
                              : null,
                        ),
                      ),
                  ],
                );
              },
            ),
            const SizedBox(height: 4),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: enabled
                    ? () {
                        draft.sets.add(_SetDraft.empty());
                        onChanged();
                      }
                    : null,
                icon: const Icon(Icons.add, size: 16),
                label: const Text('세트 추가'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SetRow extends StatelessWidget {
  const _SetRow({
    required this.index,
    required this.previous,
    required this.set,
    required this.enabled,
    this.onRemove,
  });

  final int index;
  final ExerciseSet? previous;
  final _SetDraft set;
  final bool enabled;
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final prior = previous;
    final compact =
        MediaQuery.sizeOf(context).width < 375 ||
        MediaQuery.textScalerOf(context).scale(14) > 16;
    final comparison = prior == null
        ? null
        : Text(
            '직전 ${prior.weight}kg × ${prior.reps}회',
            style: Theme.of(
              context,
            ).textTheme.bodySmall?.copyWith(color: colors.onSurfaceVariant),
          );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (compact && comparison != null)
          Padding(padding: const EdgeInsets.only(bottom: 8), child: comparison),
        Row(
          children: [
            if (compact)
              Text('$index ', style: AppTheme.figures)
            else
              SizedBox(
                width: 112,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('$index세트', style: AppTheme.figures),
                    ?comparison,
                  ],
                ),
              ),
            Expanded(child: _field(context, set.weightCtrl, '무게', 'kg')),
            const SizedBox(width: 8),
            Expanded(child: _field(context, set.repsCtrl, '반복', '회')),
            IconButton(
              tooltip: '세트 삭제',
              onPressed: enabled ? onRemove : null,
              icon: const Icon(Icons.remove_circle_outline, size: 20),
            ),
          ],
        ),
      ],
    );
  }

  Widget _field(
    BuildContext context,
    TextEditingController controller,
    String label,
    String unit,
  ) {
    return TextField(
      controller: controller,
      enabled: enabled,
      keyboardType: TextInputType.number,
      inputFormatters: [FilteringTextInputFormatter.digitsOnly],
      style: Theme.of(context).textTheme.titleMedium?.merge(AppTheme.figures),
      decoration: InputDecoration(
        isDense: true,
        labelText: label,
        suffixText: unit,
        contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 14),
        border: const OutlineInputBorder(),
      ),
    );
  }
}
