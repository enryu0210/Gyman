import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gyman/features/admin/trainers/center_trainer.dart';
import 'package:gyman/features/admin/trainers/center_trainer_repository.dart';
import 'package:gyman/features/operator/center_invitation.dart';

import 'role_data.dart';

// 테스트 화면은 가상의 센터와 이메일만 사용한다. 외부로 초대장을 보내지 않는다.
List<Override> rosterData(SampleRoster sample) => [
  ...adminData(),
  centerTrainerRepositoryProvider.overrideWithValue(sample),
];

class SampleRoster extends Fake implements CenterTrainerRepository {
  final calls = <String>[];
  String? status;
  String label = '이서연';
  String? phone;
  bool paused = false;
  bool empty = false;

  @override
  Future<TrainerRoster> roster() async => TrainerRoster.fromJson({
    'center_name': '짐앤 PT 스튜디오',
    'trainers': [
      if (!empty) ...[
        for (final (id, name, members, bookings) in [
          ('one', '강현우', 2, 3),
          ('two', label, 0, 0),
          ('three', '한지우', 3, 5),
          ('four', '최유진', 0, 0),
        ])
          {
            'id': id,
            'name': name,
            'phone': id == 'two' ? phone : '010-0000-0000',
            'active_members': members,
            'open_sessions': bookings,
            'is_manager': id == 'three',
            'paused': id == 'four' || (id == 'two' && paused),
            'hours': [
              if (id != 'two')
                for (int i = 1; i <= 7; i++)
                  {
                    'weekday': i,
                    'start_minute': i > 5 ? null : 600,
                    'end_minute': i > 5 ? null : 1140,
                  },
            ],
          },
      ],
    ],
  });

  @override
  Future<void> edit(String id, String name, String? phone) async {
    calls.add('수정 $id');
    label = name;
    this.phone = phone;
  }

  @override
  Future<void> setPaused(String id, bool paused) async {
    calls.add('중지 $id $paused');
    this.paused = paused;
  }

  @override
  Future<CenterInvitations> invites(String centerId) async =>
      CenterInvitations.fromJson({
        'trainer_count': empty ? 0 : 3,
        'invites': [
          if (status != null)
            {
              'id': 'inv',
              'recipient_name': '이준호',
              'recipient_email': 'coach@example.test',
              'expires_at': '2026-12-22T16:00:00+09:00',
              'status': status,
            },
        ],
      });
  @override
  Future<IssuedInvite> issueInvite(
    String centerId,
    String name,
    String email, {
    String? replaceId,
  }) async {
    calls.add('발급 $centerId $name $email ${replaceId ?? '-'}');
    status = 'pending';
    return IssuedInvite(
      code: 'TRN-EXAMPLE-CODE-ONLY',
      expiresAt: DateTime(2026, 12, 22, 16),
    );
  }

  @override
  Future<void> cancelInvite(String id) async {
    calls.add('취소 $id');
    status = 'revoked';
  }
}
