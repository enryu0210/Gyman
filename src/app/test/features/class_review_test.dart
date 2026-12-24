import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:gyman/domain/models/class_video_mark.dart';
import 'package:gyman/features/member/videos/member_videos_repository.dart';

void main() {
  test('승인 행이 동일한 코멘트에 연결될 때만 공개 중으로 표시한다', () {
    final row = <String, dynamic>{
      'id': 'mark',
      'video_id': 'video',
      'comment': '공개 전',
      't_ms': 1250,
      'created_at': '2026-12-24T04:00:00Z',
    };
    expect(ClassVideoMark.fromRow(row).published, isFalse);
    row['class_video_publications'] = {'mark_id': 'other'};
    expect(ClassVideoMark.fromRow(row).published, isFalse);
    row['class_video_publications'] = {'mark_id': 'mark'};
    final mark = ClassVideoMark.fromRow(row);
    expect(mark.published, isTrue);
    expect(
      mark.toInsertPayload().containsKey('class_video_publications'),
      isFalse,
    );
    expect(mark.toString(), isNot(contains('공개 전')));
  });
  test('회원 자료는 줄 바꿈이 있는 사진을 읽고 수업과 미연결이면 승인일을 쓴다', () {
    final row = <String, dynamic>{
      'mark_id': 'mark',
      't_ms': 1500,
      'comment': '확인한 문구',
      'body_part': 'knee',
      'approved_at': '2026-12-24T04:00:00Z',
      'jpeg': 'QUJD\nRA==',
    };
    final scene = ApprovedScene.fromRow(row);
    expect(scene.linked, isFalse);
    expect(scene.date.day, 24);
    expect(utf8.decode(scene.photo), 'ABCD');
    row['lesson_at'] = '2026-12-14T04:00:00Z';
    final linked = ApprovedScene.fromRow(row);
    expect(linked.linked, isTrue);
    expect(linked.date.day, 14);
    expect(linked.feedback, '확인한 문구');
  });
}
