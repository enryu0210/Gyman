import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gyman/features/admin/payments/member_payment.dart';
import 'package:gyman/features/admin/payments/payment_repository.dart';
import 'package:gyman/features/admin/payments/payment_contact.dart';

import 'monthly_report_data.dart';

List<Override> paymentData(SamplePayments repo) => [
  ...monthlyReportData(SampleReport()..expenses.seed()),
  paymentRepositoryProvider.overrideWithValue(repo),
];

// 가상 거래만 사용한다. 장부 화면과 보고서 화면은 각각 독립된 예시다.
class SamplePayments extends Fake implements PaymentRepository {
  final changes = <PaymentChange>[];
  final contactChanges = <ContactChange>[];
  final contacts = <String, List<Map<String, dynamic>>>{};

  void seedContacts() {
    contacts['a13d7b20'] = [
      {
        'id': 'latest',
        'date': '2026-12-14',
        'channel': 'phone',
        'result': 'reached',
        'note': '15일에 남은 금액을 입금하기로 함',
        'author': '한지우',
        'promised': '2026-12-15',
        'follow_up': '2026-12-16',
      },
      {
        'id': 'older',
        'date': '2026-12-12',
        'channel': 'text',
        'result': 'missed',
        'note': '결제일 안내 후 답변 대기',
        'author': '한지우',
        'follow_up': '2026-12-14',
      },
    ];
    contacts['df932f24'] = [
      {
        'id': 'other',
        'date': '2026-12-15',
        'channel': 'chat',
        'result': 'missed',
        'note': '답변 대기',
        'author': '한지우',
        'follow_up': '2026-12-17',
      },
    ];
  }

  @override
  Future<void> saveContact(
    PaymentContract contract,
    ContactChange change,
  ) async {
    contactChanges.add(change);
    if (offline) throw StateError('통신 오류');
    final history = contacts[contract.id] ??= [];
    final params = change.params;
    if (params['p_action'] == 'void') {
      history.removeAt(0);
    } else {
      history.insert(0, {
        'id': 'contact-${contactChanges.length}',
        'author': '이지훈',
        for (final key in [
          'date',
          'channel',
          'result',
          'note',
          'promised',
          'follow_up',
        ])
          key: params['p_$key'],
      });
    }
  }

  bool fail = false, offline = false;
  final rows = <Map<String, dynamic>>[
    for (final (id, member, name, base, paid, due) in [
      ('a13d7b20', 'one', '서지안', 1000000, 600000, '2026-12-12'),
      ('df932f24', 'two', '김도윤', 1200000, 900000, '2026-12-16'),
      ('a2975c11', 'two', '김도윤', 600000, 600000, null),
      ('cf079a61', 'three', '이하린', 800000, 300000, '2026-12-20'),
      ('f6a93de3', 'four', '박재현', null, 0, null),
      ('e1cd0134', 'five', '민서진', 600000, 600000, null),
    ])
      {
        'id': id,
        'member': member,
        'name': name,
        'revision': 'one',
        'price': base ?? 800000,
        'base': base,
        'paid': paid,
        'refunded': 0,
        'start': id == 'a2975c11' ? '2026-09-01' : '2026-12-01',
        'sessions': base == 600000 ? 10 : 20,
        'closed': false,
        'archived': false,
        'due': due,
        'entries': <Map<String, dynamic>>[
          if (paid > 0)
            {
              'kind': 'pay',
              'amount': paid,
              'id': 'original-$id',
              'method': 'card',
              'date': id == 'a2975c11' ? '2026-09-01' : '2026-12-01',
              'voided': false,
            },
        ],
      },
  ];
  @override
  Future<PaymentBook> load(String? member) async {
    if (fail) throw StateError('조회 실패');
    return PaymentBook.fromJson({
      'today': '2026-12-16',
      'contracts': [
        for (final row in rows)
          if (member == null || row['member'] == member)
            {
              ...row,
              if (member == null) 'entries': null,
              'contacts': member != null
                  ? contacts[row['id']]
                  : [
                      for (final contact
                          in contacts[row['id']]?.take(1) ??
                              const <Map<String, dynamic>>[])
                        {...contact}
                          ..remove('note')
                          ..remove('author'),
                    ],
            },
      ],
    });
  }

  @override
  Future<void> save(PaymentContract contract, PaymentChange change) async {
    changes.add(change);
    if (offline) throw StateError('통신 오류');
    final row = rows.singleWhere((r) => r['id'] == contract.id);
    final params = change.params;
    final entries = row['entries'] as List<Map<String, dynamic>>;
    final action = change.action;
    if (action == PaymentAction.plan) {
      row['base'] = change.amount;
      row['due'] = params['p_due'];
      return;
    }
    final payment = action == PaymentAction.pay;
    final full = action == PaymentAction.full;
    if (action == PaymentAction.voidEntry) {
      entries.singleWhere((e) => e['id'] == change.entryId)['voided'] = true;
    } else {
      if (full) row['closed'] = true;
      if (payment || full) row['due'] = params['p_due'];
      if (payment) row['base'] ??= row['price'];
      for (final e in <PaymentEntry?>[
        if (payment)
          null
        else
          ...contract.entries.where(
            (e) => full ? contract.available(e) > 0 : e.id == change.entryId,
          ),
      ]) {
        entries.insert(0, {
          'kind': action.name,
          'amount': full ? contract.available(e!) : change.amount,
          'id': 'new-${entries.length}',
          'method': (change.method ?? e!.method).name,
          'receipt': e?.id,
          'date': params['p_date'],
          'voided': false,
        });
      }
    }
    int sum(bool paid) => entries
        .where((e) => !e['voided'] && (e['kind'] == 'pay') == paid)
        .fold<int>(0, (total, e) => total + (e['amount'] as int));
    row['paid'] = sum(true);
    row['refunded'] = sum(false);
  }
}
