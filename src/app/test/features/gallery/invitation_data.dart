import 'package:flutter_test/flutter_test.dart';
import 'package:gyman/features/operator/center_invitation.dart';
import 'package:gyman/features/operator/operator_repository.dart';

/// 갤러리와 화면 테스트에서 실제 수신자나 사용 가능한 초대장을 만들지 않는다.
class SampleInvitationRepository extends Fake implements OperatorRepository {
  final calls = <String>[];
  String? status;

  @override
  Future<String> addCenter(String name) async {
    calls.add('센터 $name');
    return 'new-center';
  }

  @override
  Future<CenterInvitations> invites(String centerId) async =>
      CenterInvitations.fromJson({
        'manager_count': 0,
        'invites': [
          if (status != null)
            {
              'id': 'invite',
              'recipient_email': 'studio@example.test',
              'recipient_name': '윤지현',
              'status': status,
              'expires_at': '2026-12-22T16:00:00+09:00',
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
      code: 'ADM-EXAMPLE-CODE-ONLY',
      expiresAt: DateTime(2026, 12, 22, 16),
    );
  }

  @override
  Future<void> cancelInvite(String id) async {
    calls.add('취소 $id');
    status = 'revoked';
  }
}
