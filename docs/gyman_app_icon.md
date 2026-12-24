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

2026년 12월 24일에 기존 [앱 아이콘](../src/app/assets/brand/icon_ios.png)을 참조해 내장 이미지 생성 도구로 새 원본을 만들었다. 어두운 배경과 색이 비슷했던 바벨과 G 아래쪽을 밝게 바꿨다. 같은 원본에서 모든 크기를 내보냈다.

**최종 제작 프롬프트 한국어본**

> 첨부한 Gyman 아이콘을 바탕으로 대비가 높은 1대1 정사각형 앱 아이콘 한 개를 제작한다. 원형 대문자 G의 윗부분이 오른쪽 위로 상승하는 화살표로 이어지고 양쪽에 대칭으로 바벨 원판이 있는 구도를 유지한다. 윗부분과 화살표는 볼트 라임 #C6FF00, G 아래쪽과 가로획, 바벨과 양쪽 원판은 밝은 회백색 #ECEEE9, 배경은 네 모서리까지 잉크 블랙 #16181D로 채운다. 화살표 아래쪽과 G 사이에 어두운 여백을 명확하게 둔다. 두꺼운 획, 매끈한 곡선과 균일한 원판 간격으로 작은 크기에서도 읽히게 한다. 심볼은 폭 약 75%, 높이 약 54%로 중앙에 배치한다. 1024×1024 불투명 PNG를 목표로 한다. 평면적인 세 가지 색상과 각진 모서리를 사용하고 글씨, 테두리, 질감, 그라데이션, 입체 효과, 그림자, 목업은 제외한다.

Chrome에서 PNG 9개와 ICO 1개가 열리는지 확인했다. 모든 PNG는 8비트 sRGB이며 알파 채널이 없다. ICO에는 세 크기의 PNG가 들어 있다. 실제 등록과 배포는 진행하지 않았다. 기존 앱, 스플래시와 웹에 연결된 아이콘을 교체할 때는 이 원본을 기준으로 각 크기를 다시 생성한다.
