import 'package:gyman/features/admin/reports/operating_expense.dart';

// 고정비의 전월 복사와 항목 수정을 화면에서 재현한다. 실제 권한·중복 검사는 SQL 테스트에서 수행한다.
class SampleExpenses {
  int revision = 0;
  bool zero = false;
  bool loseResponse = false;
  final entries = <Map<String, dynamic>>[];
  final previous = <Map<String, dynamic>>[];
  static const staff = {'a': '강현우', 'b': '한지우'};

  void seed({bool preview = false}) {
    final fixed = [
      row('rent', '본관 임대료', 800000),
      row('salary', '강현우', 600000, trainer: 'a'),
      row('salary', '한지우', 400000, trainer: 'b'),
      row('utilities', '건물 관리비', 100000),
    ];
    if (preview) {
      previous.addAll(fixed);
      return;
    }
    entries.addAll([
      ...fixed,
      row('marketing', '신규 등록 광고', 120000, fixed: false),
      row('maintenance', '러닝머신 정비', 60000, fixed: false),
    ]);
  }

  Map<String, dynamic> row(
    String category,
    String title,
    int amount, {
    bool fixed = true,
    String? trainer,
  }) => {
    'id': 'e${++revision}',
    'category': category,
    'title': title,
    'fixed': fixed,
    'amount': amount,
    'trainer_id': trainer,
  };

  Map<String, dynamic> get json => {
    'entries': entries,
    'copyable': previous,
    'zero': zero,
    'revision': 'v$revision',
    'staff': [
      for (final t in staff.entries)
        {'id': t.key, 'name': t.value, 'paused': false},
    ],
  };

  void save(ExpenseChange change) {
    revision++;
    zero = change.action == ExpenseAction.zero;
    if (change.id != null) entries.removeWhere((e) => e['id'] == change.id);
    switch (change.action) {
      case ExpenseAction.copy:
        for (final e in previous) {
          entries.add({...e, 'copied_from': e['id']});
        }
        previous.clear();
      case ExpenseAction.create:
      case ExpenseAction.edit:
        entries.add(
          row(
            change.category!.name,
            change.title ?? staff[change.trainerId]!,
            change.amount!,
            fixed: change.fixed!,
            trainer: change.trainerId,
          ),
        );
      case ExpenseAction.delete:
      case ExpenseAction.zero:
      case ExpenseAction.reset:
        break;
    }
    if (loseResponse) throw StateError('저장 응답 없음');
  }
}
