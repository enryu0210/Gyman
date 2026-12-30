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

// 앱이 하위 경로에 배포돼도 현재 화면의 라우트 대신 문서 기준 경로를 따른다.
@JS('document.baseURI')
external String get _baseUri;
Uri get setReviewUri => Uri.parse(_baseUri).resolve('workout/index.html');

@JS('gymanBindWorkout')
external String _bind(JSFunction handler);
@JS('gymanUnbindWorkout')
external void unbindWorkout(String key);

String bindWorkout(Future<bool> Function(String) save) {
  Future<JSBoolean> receive(JSString payload) async => (await save(payload.toDart)).toJS;
  return _bind(((JSString payload) => receive(payload).toJS).toJS);
}
