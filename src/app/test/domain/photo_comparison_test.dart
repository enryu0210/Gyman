import 'package:flutter_test/flutter_test.dart';
import 'package:gyman/domain/photo_comparison.dart';
import 'package:gyman/domain/models/body_assessment.dart';

const view = BodyPhotoView.front;
final today = DateTime.utc(2026, 12, 23, 15);
BodyAssessment sample(
  int days, {
  bool reviewed = true,
  String member = 'm',
  BodyPhotoView direction = view,
  String? path,
}) => BodyAssessment(
  id: '$days',
  memberId: member,
  assessedAt: today.subtract(Duration(days: days)),
  trainerComment: reviewed ? '검토' : '  ',
  photos: {direction: path ?? '$member/$days/${direction.code}.jpg'},
);

void main() {
  test('시간대가 달라도 한국 날짜로 자정을 나눈다', () {
    expect(photoDay(today), DateTime.utc(2026, 12, 24));
    expect(
      photoDay(today.subtract(const Duration(seconds: 1))),
      DateTime.utc(2026, 12, 23),
    );
  });
  for (final w in photoIntervals) {
    test('$w주 정확한 짝과 실제 경과일', () {
      final rows = photoHistory(
        [sample(84), sample(28), sample(0), sample(56)],
        'm',
        view,
        trainer: false,
      );
      final pair = comparePhotos(rows, null, w);
      expect(pair.days, w * 7);
      expect(pair.previous!.id, '${w * 7}');
    });
  }
  test('경계는 양쪽 7일이고 같은 거리면 최근을 선택한다', () {
    final rows = photoHistory(
      [sample(35), sample(21), sample(0)],
      'm',
      view,
      trainer: false,
    );
    expect(comparePhotos(rows, null, 4).days, 21);
    expect(comparePhotos([sample(0), sample(35)], null, 4).days, 35);
    expect(
      comparePhotos([sample(0), sample(20), sample(36)], null, 4).days,
      isNull,
    );
  });
  test('기준일 변경과 이전 선택값 철회', () {
    final rows = [sample(0), sample(27), sample(56)];
    expect(comparePhotos(rows, '27', 4).days, 29);
    expect(comparePhotos(rows, '없음', 4).days, 27);
  });
  test('다른 회원·방향·경로와 미검수 기록을 걸러낸다', () {
    final list = [
      sample(0),
      sample(28, reviewed: false),
      sample(29, direction: BodyPhotoView.side),
      sample(26, member: 'b'),
      sample(30, path: 'm/28/front.jpg'),
    ];
    expect(photoHistory(list, 'm', view, trainer: false).length, 1);
    expect(photoHistory(list, 'm', view, trainer: true).length, 2);
  });
}
