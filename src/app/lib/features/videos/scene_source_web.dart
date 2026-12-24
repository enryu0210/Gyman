import 'dart:js_interop';

@JS('gymanHasPose')
external bool get hasPoseAnalysis;
@JS('gymanReview')
external JSPromise<JSString> _review(
  int job,
  String url,
  int time,
  JSFunction progress,
);
@JS('gymanStopReview')
external void _stop(int job);

class SceneSource {
  static int _next = 0;
  final int _job = ++_next;
  // 원본과 모델 입력은 웹 브라우저에 남기고 Flutter에는 후보와 미리보기만 넘긴다.
  Future<String> read(
    String url,
    int time,
    void Function(int) progress,
  ) async => (await _review(_job, url, time, progress.toJS).toDart).toDart;
  void cancel() => _stop(_job);
}
