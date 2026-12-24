import 'models/body_assessment.dart';

const photoIntervals = [4, 8, 12];
const photoTolerance = 7;

// 한국 센터의 촬영일을 어느 기기에서 열어도 같은 달력 날짜로 비교한다.
DateTime photoDay(DateTime time) {
  final korea = time.toUtc().add(const Duration(hours: 9));
  return DateTime.utc(korea.year, korea.month, korea.day);
}

List<BodyAssessment> photoHistory(
  Iterable<BodyAssessment> rows,
  String memberId,
  BodyPhotoView view, {
  required bool trainer,
}) {
  final result = rows
      .where(
        (row) =>
            row.memberId == memberId &&
            (trainer || row.isVisibleToMember) &&
            row.photos[view] ==
                BodyAssessment.photoPath(
                  memberId: memberId,
                  assessmentId: row.id,
                  view: view,
                ),
      )
      .toList();
  result.sort((a, b) {
    final order = b.assessedAt.compareTo(a.assessedAt);
    return order != 0 ? order : b.id.compareTo(a.id);
  });
  return result;
}

class PhotoComparison {
  final BodyAssessment current;
  final BodyAssessment? previous;
  final int weeks;
  const PhotoComparison(this.current, this.previous, this.weeks);
  DateTime get target =>
      photoDay(current.assessedAt).subtract(Duration(days: 7 * weeks));
  int? get days => previous == null
      ? null
      : photoDay(
          current.assessedAt,
        ).difference(photoDay(previous!.assessedAt)).inDays;
}

// 예정일을 놓쳤어도 앞뒤 한 주까지만 허용한다. 같은 차이면 더 최근 촬영을 쓴다.
PhotoComparison comparePhotos(
  List<BodyAssessment> history,
  String? selectedId,
  int weeks,
) {
  if (!photoIntervals.contains(weeks) || history.isEmpty) throw ArgumentError();
  final current = history.firstWhere(
    (row) => row.id == selectedId,
    orElse: () => history.first,
  );
  final target = photoDay(
    current.assessedAt,
  ).subtract(Duration(days: 7 * weeks));
  var best = photoTolerance + 1;
  BodyAssessment? previous;
  for (final row in history) {
    final distance = photoDay(row.assessedAt).difference(target).inDays.abs();
    if (row.memberId != current.memberId || distance >= best) continue;
    previous = row;
    best = distance;
  }
  return PhotoComparison(current, previous, weeks);
}
