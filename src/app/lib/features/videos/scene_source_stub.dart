bool get hasPoseAnalysis => false;

class SceneSource {
  Future<String> read(String url, int time, void Function(int) progress) =>
      Future.error(UnsupportedError('웹에서 장면을 확인해 주세요.'));
  void cancel() {}
}
