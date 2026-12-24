import 'dart:js_interop';
import 'dart:typed_data';

@JS('gymanPhotoJpeg')
external JSPromise<JSUint8Array> _jpeg(JSUint8Array bytes);

// 브라우저가 사진의 회전 정보를 반영한 뒤 원본 위치 정보를 제거한다.
Future<Uint8List> jpeg(Uint8List bytes) async =>
    (await _jpeg(bytes.toJS).toDart).toDart;
