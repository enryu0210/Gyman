enum ExpenseCategory {
  salary('트레이너 기본급', true),
  rent('임대료', true),
  utilities('관리비·공과금', true),
  marketing('광고·마케팅', false),
  equipment('장비 구매', false),
  maintenance('장비 유지보수', false),
  other('기타', false);

  const ExpenseCategory(this.label, this.defaultFixed);
  final String label;
  final bool defaultFixed;
}

class ExpenseEntry {
  final String id, title;
  final ExpenseCategory category;
  final String? trainerId;
  final int amount;
  final bool fixed, copied;
  String get kind => fixed ? '고정비' : '변동비';

  ExpenseEntry.fromJson(Map<String, dynamic> data)
    : id = data['id'] as String,
      title = data['title'] as String,
      category = ExpenseCategory.values.byName(data['category'] as String),
      trainerId = data['trainer_id'] as String?,
      amount = (data['amount'] as num).toInt(),
      fixed = data['fixed'] as bool,
      copied = data['copied_from'] != null;
}

class ExpenseBook {
  final String revision;
  final bool confirmedZero;
  final List<ExpenseEntry> entries, copyable;
  final Map<String, String> staff;
  ExpenseBook.fromJson(Map<String, dynamic> data)
    : revision = data['revision'] as String,
      confirmedZero = data['zero'] as bool,
      entries = [
        for (final item in data['entries'] as List) ExpenseEntry.fromJson(item),
      ],
      copyable = [
        for (final item in data['copyable'] as List)
          ExpenseEntry.fromJson(item),
      ],
      staff = {
        for (final t in data['staff'] as List)
          t['id'] as String:
              '${t['name']}${t['paused'] == true ? ' (활동 중지)' : ''}',
      };

  bool get entered => confirmedZero || entries.isNotEmpty;
  int _sum(bool fixed) =>
      entries.where((e) => e.fixed == fixed).fold(0, (n, e) => n + e.amount);
  int get fixed => _sum(true);
  int get variable => _sum(false);
  int get total => fixed + variable;
  int get salaries => entries
      .where((e) => e.category == ExpenseCategory.salary)
      .fold(0, (n, e) => n + e.amount);
  String get state => confirmedZero
      ? '0원 확인'
      : entered
      ? '입력분 기준'
      : '운영비 미입력';
}

enum ExpenseAction { create, edit, delete, copy, zero, reset }

class ExpenseChange {
  const ExpenseChange(
    this.action, {
    this.id,
    this.category,
    this.title,
    this.amount,
    this.fixed,
    this.trainerId,
  });
  final ExpenseAction action;
  final String? id, title, trainerId;
  final int? amount;
  final ExpenseCategory? category;
  final bool? fixed;

  Map<String, dynamic> get params => {
    'p_action': action.name,
    'p_id': ?id,
    'p_title': ?title,
    'p_category': ?category?.name,
    'p_fixed': ?fixed,
    'p_amount': ?amount,
    'p_trainer_id': ?trainerId,
  };
}
