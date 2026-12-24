# Gyman 앱 아이콘 사용 안내

![Gyman 등록용 아이콘](../assets/brand/Gyman/Gyman-Kakao-128.png)

**카카오디벨로퍼스에는 [Gyman-Kakao-128.png](../assets/brand/Gyman/Gyman-Kakao-128.png)를 선택한다.** 앱 관리 페이지에서 앱 → 일반 → 앱 기본 정보 → 앱 아이콘으로 이동한다. 파일은 128×128px, 8,430바이트로 카카오의 권장 크기와 250KB 미만 조건을 충족한다. [카카오 앱 설정 안내](https://developers.kakao.com/docs/ko/app-setting/app)

## 플랫폼별 파일

[전체 ZIP](../assets/brand/Gyman-icons.zip) · [개별 파일 폴더](../assets/brand/Gyman/)

| 사용처 | 파일 | 크기 |
|---|---|---|
| 카카오 로그인 동의창과 앱 정보 | [Gyman-Kakao-128.png](../assets/brand/Gyman/Gyman-Kakao-128.png) | 128×128 |
| iOS 앱과 앱스토어용 Xcode 이미지 자산 | [Gyman-AppStore-1024.png](../assets/brand/Gyman/Gyman-AppStore-1024.png) | 1024×1024 |
| 웹 로고와 설치형 웹 앱 | [gyman-512.png](../assets/brand/Gyman/web/gyman-512.png) · [gyman-192.png](../assets/brand/Gyman/web/gyman-192.png) | 512×512 · 192×192 |
| iPhone과 iPad 홈 화면 바로가기 | [apple-touch-icon.png](../assets/brand/Gyman/web/apple-touch-icon.png) | 180×180 |
| 브라우저 탭과 즐겨찾기 | [favicon.ico](../assets/brand/Gyman/web/favicon.ico) · [PNG 16](../assets/brand/Gyman/web/favicon-16.png) · [PNG 32](../assets/brand/Gyman/web/favicon-32.png) · [PNG 48](../assets/brand/Gyman/web/favicon-48.png) | 16·32·48px |
| 추후 다른 크기로 내보낼 때 쓰는 원본 | [Gyman-master.png](../assets/brand/Gyman/source/Gyman-master.png) | 1254×1254 |

앱스토어용은 모서리를 미리 둥글게 자르지 않은 불투명 정사각형이다. 운영체제가 표시 환경에 맞춰 모서리를 처리한다. [Apple 앱 아이콘 지침](https://developer.apple.com/design/human-interface-guidelines/app-icons/)

웹은 브라우저 탭용 ICO와 홈 화면용 PNG를 구분했다. 192px와 512px 파일 모두 중심에서 바깥쪽까지 주요 도형이 너비의 약 36.6% 안에 들어와 원형으로 표시해도 바벨 끝이 잘리지 않는다. [웹 아이콘 선택](https://web.dev/articles/icons-and-browser-colors) · [웹 앱 아이콘 안전 영역](https://web.dev/articles/maskable-icon)

## 제작과 확인

2026년 12월 24일에 당시 앱 아이콘을 참조해 내장 이미지 생성 도구로 새 원본을 만들었다. 어두운 배경과 색이 비슷했던 바벨과 G 아래쪽을 밝게 바꿨다. 같은 원본에서 모든 크기를 내보냈다.

**최종 제작 프롬프트 한국어본**

> 첨부한 Gyman 아이콘을 바탕으로 대비가 높은 1대1 정사각형 앱 아이콘 한 개를 제작한다. 원형 대문자 G의 윗부분이 오른쪽 위로 상승하는 화살표로 이어지고 양쪽에 대칭으로 바벨 원판이 있는 구도를 유지한다. 윗부분과 화살표는 볼트 라임 #C6FF00, G 아래쪽과 가로획, 바벨과 양쪽 원판은 밝은 회백색 #ECEEE9, 배경은 네 모서리까지 잉크 블랙 #16181D로 채운다. 화살표 아래쪽과 G 사이에 어두운 여백을 명확하게 둔다. 두꺼운 획, 매끈한 곡선과 균일한 원판 간격으로 작은 크기에서도 읽히게 한다. 심볼은 폭 약 75%, 높이 약 54%로 중앙에 배치한다. 1024×1024 불투명 PNG를 목표로 한다. 평면적인 세 가지 색상과 각진 모서리를 사용하고 글씨, 테두리, 질감, 그라데이션, 입체 효과, 그림자, 목업은 제외한다.

Chrome에서 PNG 9개와 ICO 1개가 열리는지 확인했다. 모든 PNG는 8비트 sRGB이며 알파 채널이 없다. ICO에는 세 크기의 PNG가 들어 있다. 실제 등록과 배포는 진행하지 않았다. 이어 아래와 같이 같은 원본을 앱과 웹에 적용했다.

## 앱과 웹에 적용한 결과

| 화면 | 시작 화면 | 로그인 |
|---|---|---|
| 휴대폰 너비의 Chrome · 밝은 모드 | [390×844](screenshots/2026-12-24-brand/launch-390.png) | [390×844](screenshots/2026-12-24-brand/login-390.png) |
| 데스크톱 Chrome · 어두운 모드 | [1280×800](screenshots/2026-12-24-brand/launch-1280.png) | [1280×800](screenshots/2026-12-24-brand/login-1280.png) |

- Android·iOS·Windows 실행 아이콘과 로그인·가입 상단에 같은 G와 바벨 심볼을 적용했다. 화면 안에서 운동을 뜻하는 아령 아이콘과 카카오·Google 로그인 버튼은 각 기능을 구분할 수 있도록 유지했다.
- iOS와 Android 11 이하, 웹은 [같은 시작 화면](../src/app/assets/brand/splash_logo.png)을 쓴다. Android 12 이상은 [여백을 둔 심볼](../src/app/assets/brand/splash_bolt.png)을 쓴다. 배경은 원본 가장자리에 맞춘 어두운 색 `#090A0E`다. 라이트·다크 모드에서 동일하다.
- Android 알림과 테마 아이콘에는 [단색 벡터](../src/app/android/app/src/main/res/drawable/ic_gyman_status.xml)를 별도로 연결했다. 기기가 색을 입힐 때 배경을 제외한 G와 바벨의 모양만 보이게 했다. [Android 알림 아이콘 안내](https://developer.android.com/studio/write/create-app-icons) · [테마 아이콘 안내](https://developer.android.com/develop/ui/compose/system/icon_design_adaptive)
- 웹은 브라우저 탭, 설치 아이콘, 홈 화면 바로가기, 약관·개인정보 처리방침·지원·체험·운영표 헤더와 자세 분석 시제품의 로고를 교체했다. [시작 처리 코드](../src/app/web/launch.js)는 Flutter가 첫 화면을 그리면 즉시 로고를 닫는다. 시작 스크립트 오류가 발생하거나 15초 이상 지연되면 다시 시도할 수 있다.

### 재생성과 검증

기존 생성기는 예전 심볼을 다시 합성하므로 등록용 원본을 직접 사용하는 [동기화 도구](../src/app/tool/brand/sync_brand.cjs)로 교체했다. Chrome과 Node에서 불러올 수 있는 `playwright-core`가 필요하다. 앱 폴더에서 다음 순서로 실행한다. 아이콘 모양이 달라질 때는 Android의 단색 벡터도 함께 갱신한다.

```powershell
node tool/brand/sync_brand.cjs
dart run flutter_launcher_icons
dart run flutter_native_splash:create
```

[웹 검사](../src/app/tool/brand/check_web.cjs)는 센터 리허설용으로 빌드한 폴더를 첫 인수로 받는다. 둘째 인수는 화면 캡처를 저장할 폴더다. 자세 분석 모델과 가상 예시가 준비돼 있을 때 `--studio`를 붙여 시제품도 검사한다.

```powershell
node tool/brand/check_web.cjs $webRoot $captureFolder --studio
```

2026년 12월 24일 격리 웹에서 두 화면 크기의 로그인 전환, 시작 스크립트 로드 실패와 재시도, 부속 페이지 5개와 자세 분석 화면을 확인했다. 브라우저와 설치형 웹 아이콘, 앱에 포함된 로그인 이미지를 등록용 원본과 대조했다. 루트와 `/Gyman/` 하위 경로의 스플래시·로그인, 360px·1180px 체험 측정표와 인쇄용 운영표 두 쪽도 확인했다. Dart 분석과 Chrome 회귀 시험 193개가 통과했다.

Android는 리소스 컴파일·연결 및 5단계 해상도를 확인했다. iOS는 아이콘 21개 파일의 크기와 불투명 여부, 앱스토어용 원본의 픽셀 일치, 3단계 시작 화면을 대조했다. Windows는 ICO 안의 256px 이미지를 확인했다. 실제 기기 실행, 앱스토어·카카오 등록, 공개 웹 배포는 진행하지 않았다.
