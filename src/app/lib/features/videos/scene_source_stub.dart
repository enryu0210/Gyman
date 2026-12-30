bool get hasPoseAnalysis => false;

class SceneSource {
  Future<String> read(String url, int time, void Function(int) progress) =>
      Future.error(UnsupportedError('웹에서 장면을 확인해 주세요.'));
  void cancel() {}
}

Uri get setReviewUri => throw UnsupportedError('분석 모델이 있는 웹에서 열어 주세요.');

String bindWorkout(Future<bool> Function(String) save) => '';
void unbindWorkout(String key) {}
