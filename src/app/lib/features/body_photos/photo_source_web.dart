import 'dart:js_interop';
import 'dart:typed_data';

@JS('gymanAnalyzePhoto')
external JSPromise<JSString> _analyze(int id, JSUint8Array bytes);
@JS('gymanStopPhoto')
external void _stop(int id);

// 작업을 닫을 때 해당 사진의 연산만 중지하고 다른 화면의 작업은 건드리지 않는다.
class PhotoSource {
  static int _next = 0;
  final int _id = ++_next;
  Future<String> read(Uint8List jpeg) async =>
      (await _analyze(_id, jpeg.toJS).toDart).toDart;
  void cancel() => _stop(_id);
}
