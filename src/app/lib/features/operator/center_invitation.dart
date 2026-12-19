import '../../core/util/date_format_ko.dart';

enum InviteStatus {
  pending('수락 대기'),
  accepted('수락 완료'),
  revoked('취소됨'),
  expired('기간 만료');

  const InviteStatus(this.label);
  final String label;
}

class AdminInvite {
  final String id;
  final String name;
  final String email;
  final InviteStatus status;
  final DateTime expiresAt;

  AdminInvite.fromJson(Map<String, dynamic> row)
    : id = row['id'] as String,
      name = row['recipient_name'] as String,
      email = row['recipient_email'] as String,
      status = InviteStatus.values.byName(row['status'] as String),
      expiresAt = DateTime.parse(row['expires_at'] as String).toLocal();
}

class CenterInvitations {
  final int managerCount;
  final List<AdminInvite> invites;

  CenterInvitations.fromJson(Map<String, dynamic> row)
    : managerCount = (row['manager_count'] as num).toInt(),
      invites = [
        for (final i in row['invites'] as List) AdminInvite.fromJson(i),
      ];
}

// 수신자를 한 명으로 고정하고 메일 헤더를 바꾸는 제어 문자나 구분자를 허용하지 않는다.
bool isInviteEmail(String email) =>
    email.length <= 254 &&
    RegExp(
      r'^[a-zA-Z0-9_+-]+([.][a-zA-Z0-9_+-]+)*@[a-zA-Z0-9-]+([.][a-zA-Z0-9-]+)+$',
    ).hasMatch(email);

/// 원문은 방금 발급한 화면에만 전달한다. 목록이나 디스크에 보관하지 않는다.
class IssuedInvite {
  const IssuedInvite({required this.code, required this.expiresAt});

  final String code;
  final DateTime expiresAt;

  String message(String center) =>
      'Gyman에서 $center 관리자 업무를 맡아 주세요.\n\n'
      '초대 코드\n$code\n'
      '수락 기한  ${formatKoreanDateTime(expiresAt.toUtc().add(const Duration(hours: 9)))} (한국 시간)\n\n'
      '이 메일을 받은 주소로 Gyman에 가입하며 초대 코드를 입력해 주세요. '
      '이미 가입했다면 계정 연결 화면에서, 같은 센터 트레이너라면 설정에서 수락해 주세요.\n'
      '초대 코드를 다른 사람에게 공유하지 마세요.';

  Uri mail(String center, String email) {
    if (!isInviteEmail(email)) throw const FormatException('이메일 형식 오류');
    // 메일 앱마다 + 문자를 다르게 다루므로 제목과 본문을 각각 인코딩한다.
    final body = Uri.encodeComponent(message(center));
    final title = Uri.encodeComponent('Gyman 센터 관리자 초대');
    return Uri(
      scheme: 'mailto',
      path: email,
      query: 'subject=$title&body=$body',
    );
  }
}
