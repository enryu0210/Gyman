# 로컬 변경 파일 정리

2026년 12월 15일, `feat/ios-beta`의 `7c60d83`에서 확인한 파일 9개 중 Windows 빌드에 쓰는 2개는 Git에 반영하고 7개는 저장소 밖에 보관했다. 앱의 아이콘과 패키지 버전은 유지했다.

## Windows 플러그인 등록

채팅 사진과 수업 영상을 선택하는 `image_picker`는 Windows에서 `image_picker_windows`를 거쳐 `file_selector_windows`를 사용한다. 잠금 파일에 이미 포함된 플러그인이므로 별도 의존성을 추가할 필요가 없다.

| 파일 | 역할 |
|---|---|
| `src/app/windows/flutter/generated_plugin_registrant.cc` | 앱 시작 시 Flutter 엔진에 파일 선택 플러그인을 등록한다. |
| `src/app/windows/flutter/generated_plugins.cmake` | Windows 빌드에 해당 플러그인을 포함하고 앱에 연결한다. |

두 파일 모두 동일한 `pubspec.lock`으로 `flutter pub get --offline --enforce-lockfile`을 실행한 결과와 바이트 단위로 일치했다. 줄바꿈 외에 플러그인 목록도 바뀌었으므로 두 파일을 함께 반영했다.

## 로컬 보관 파일

| 기존 경로 | 용도와 보관 이유 |
|---|---|
| `assets/branding/gyman_icon.svg` | 주황색 G 아이콘의 편집 가능한 벡터 시안이다. |
| `assets/branding/gyman_icon_1024.png` | 1024×1024 크기의 시안 이미지다. |
| `assets/branding/gyman_icon_512.png` | 512×512 크기의 시안 이미지다. |
| `assets/branding/gyman_icon_192.png` | 192×192 크기의 시안 이미지다. |
| `package.json` | 빈 객체로, 의존성과 실행 명령이 없다. |
| `package-lock.json` | 루트 npm 패키지 잠금 파일로, 패키지 목록이 비어 있다. |
| `node_modules/.package-lock.json` | npm이 관리하는 설치 기록으로, 설치된 패키지가 없다. |

앱 아이콘 생성에는 [Flutter 설정](../src/app/pubspec.yaml)의 `src/app/assets/brand/` 파일을 사용한다. 위 시안은 앱과 빌드에서 참조하지 않는다. 보관한 파일은 기존 상대 경로를 유지했으며 동기화 전 백업과 SHA-256을 대조했다.

루트에서 npm 도구를 실행할 때 설치 결과가 커밋에 섞이지 않도록 `/node_modules/`만 Git에서 제외했다. 향후 실제 npm 프로젝트를 추가하면 `package.json`과 `package-lock.json`은 변경 목록에 표시된다.

## 검증 결과

실제 환경 설정을 읽지 않도록 임시 복사본에서 빈 테스트 설정 파일을 사용했다. 정적 분석에서 문제가 발견되지 않았고 Flutter 테스트 430건이 통과했다. Windows 디버그 빌드 후 `gyman.exe`와 같은 폴더에서 `file_selector_windows_plugin.dll`을 확인했다. 파일 선택 창을 열어 사진이나 영상을 전송하는 동작은 확인하지 않았다.
