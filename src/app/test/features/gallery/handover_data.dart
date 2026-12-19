import 'package:flutter_test/flutter_test.dart';
import 'package:gyman/features/admin/handover/handover_repository.dart';

// 갤러리에서 실제 계정이나 예약을 변경하지 않고 인계 전후의 명단을 확인한다.
class SampleHandover extends Fake implements HandoverRepository {
  bool transferred = false;

  @override
  Future<HandoverOverview> load() async => HandoverOverview.fromJson({
    'trainers': [
      {'id': 'one', 'name': '강현우', 'suffix': '2870'},
      {'id': 'two', 'name': '이서연', 'suffix': '7635'},
      {'id': 'three', 'name': '한지우', 'suffix': '1420'},
    ],
    'members': [
      for (final (id, name, suffix, owner, contracts, left, bookings) in [
        ('a', '김도윤', '6301', transferred ? 'three' : 'one', 2, 15, 2),
        ('b', '박수진', '2194', 'three', 1, 12, 3),
        ('c', '이서윤', '6582', 'one', 1, 3, 1),
        ('d', '정유진', '4709', 'three', 1, 5, 1),
        ('e', '최민준', '3384', 'three', 1, 9, 1),
      ])
        {
          'id': id,
          'name': name,
          'suffix': suffix,
          'trainer_id': owner,
          'trainer': owner == 'one' ? '강현우' : '한지우',
          'contracts': contracts,
          'remaining': left,
          'bookings': bookings,
          'linked': id != 'c',
          'mixed': false,
          'revision': 'example-$owner',
        },
    ],
    'history': [
      if (transferred)
        {
          'name': '김도윤',
          'previous': '강현우',
          'next': '한지우',
          'actor': '윤지현',
          'created_at': '2026-12-19T14:30:00+09:00',
          'contracts': 2,
          'remaining': 15,
          'bookings': 2,
        },
    ],
  });

  @override
  Future<HandoverSchedule> schedule(
    HandoverMember member,
    String nextId,
  ) async => HandoverSchedule.fromJson({
    'warnings': [
      if (nextId == 'two')
        {'time': '2026-12-21 10:00', 'status': 'conflict'}
      else
        {'time': '2026-12-23 19:30', 'status': 'outside'},
    ],
  });

  @override
  Future<void> transfer(HandoverMember member, String nextId) async {
    expect(member.id, 'a');
    expect(nextId, 'three');
    transferred = true;
  }
}
