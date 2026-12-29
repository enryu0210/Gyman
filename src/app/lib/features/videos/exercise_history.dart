/// 같은 회원·종목·방향 안에서 한 영상의 마지막 평가만 그래프에 사용한다.
/// 이전 수정본은 코치 검토 기록에 그대로 남긴다.
class ExerciseGoal {
  final num low, high;
  const ExerciseGoal(this.low, this.high);

  String assess(num? value) => value == null
      ? 'unknown'
      : value >= low && value <= high
      ? 'inside'
      : 'outside';

  num distance(num value) => value < low
      ? low - value
      : value > high
      ? value - high
      : 0;

  static ExerciseGoal? parse(String a, String b, String exercise) {
    final low = num.tryParse(a.trim()), high = num.tryParse(b.trim());
    final signed = exercise == 'side' || exercise == 'front';
    if (low == null ||
        high == null ||
        !low.isFinite ||
        !high.isFinite ||
        low > high ||
        low < (signed ? -500 : 0) ||
        high > (signed ? 500 : 180)) {
      return null;
    }
    return ExerciseGoal(low, high);
  }
}

typedef ExerciseRow = Map<String, dynamic>;

const verdicts = {'inside': '범위 안', 'outside': '범위 밖', 'unknown': '판단 보류'};

const metrics = {
  'front': '선 자세 대비 최저점 무릎 간격 변화',
  'side': '정강이 길이 대비 골반 깊이',
  'bench': '하단 팔꿈치 각도',
  'deadlift': '시작 고관절 각도',
  'lunge': '최저점 앞 무릎 각도',
};

List<ExerciseRow> chartRows(List<ExerciseRow> newestFirst) {
  final seen = <String>{};
  final result = newestFirst
      .where(
        (row) =>
            seen.add(row['video_id'] as String) &&
            (row['corrected'] ?? row['measured']) != null &&
            row['verdict'] != 'unknown',
      )
      .toList();
  result.sort(
    (a, b) =>
        DateTime.parse(a['filmed']).compareTo(DateTime.parse(b['filmed'])),
  );
  return result.length > 6 ? result.sublist(result.length - 6) : result;
}
