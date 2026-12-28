import 'dart:js_interop';
import 'dart:typed_data';
import '../../domain/photo_quality.dart';

@JS('gymanStartGuide')
external JSPromise<JSUint8Array> _start(
  int id,
  JSObject host,
  String view,
  JSFunction update,
  JSUint8Array? previous,
  JSFunction quality,
  int size,
);
@JS('gymanStopGuide')
external void _stop(int id);

class LiveSource {
  static int _next = 0;
  final int _id = ++_next;

  // 브라우저 안에서만 영상을 다루고 완료된 사진 한 장만 Flutter로 넘긴다.
  Future<Uint8List> capture(
    Object host,
    String view,
    void Function(String, int) update,
    Uint8List? previous,
  ) async => (await _start(
    _id,
    host as JSObject,
    view,
    update.toJS,
    previous?.toJS,
    ((JSUint8Array pixels) => photoQuality(
      pixels.toDart,
      qualitySize,
      qualitySize,
    )).toJS,
    qualitySize,
  ).toDart).toDart;
  void cancel() => _stop(_id);
}
