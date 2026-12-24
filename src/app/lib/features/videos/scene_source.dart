// 네이티브 빌드에서도 초안 작성과 승인 취소는 가능하다. 영상 프레임 추출은 웹에서 실행한다.
export 'scene_source_stub.dart'
    if (dart.library.js_interop) 'scene_source_web.dart';
