# 바로가기와 하단 탭 개편

2026년 12월 16일 · [화면별 비교](compare.html#shortcuts) · [아이콘 후보와 제품 사례](icon-references.md) · [디자인 기준](../../DESIGN.md)

**회원 홈은 가로형 두 열을 기본으로 쓴다.** 아이콘을 22에서 28로 키우고 이름을 옆으로 옮겼다. 폭 390의 기본 글자 크기에서 바로가기 높이는 약 110에서 62로 줄었다. 아래 수치는 모두 Flutter 논리 픽셀 기준이다.

| [변경 전 · 폭 390](after/member.png) | [변경 후 · 폭 390](shortcuts/member.png) | [카드형 · 폭 320](shortcuts/card.png) | [글자 1.4배 · 폭 320](shortcuts/large.png) |
|---|---|---|---|
| <img src="after/member.png" width="195" alt="아이콘 아래에 이름이 있는 기존 회원 홈"> | <img src="shortcuts/member.png" width="195" alt="가로형 바로가기와 하단 탭"> | <img src="shortcuts/card.png" width="160" alt="좁은 화면의 두 열 카드"> | <img src="shortcuts/large.png" width="160" alt="큰 글자의 한 열 배치와 어두운 테마"> |

## 배치와 이동

- [공용 메뉴](../../src/app/lib/core/widgets/app_menu_grid.dart)는 글꼴과 글자 배율을 적용해 각 이름과 배지의 너비를 잰다. 가로로 나란히 놓기 어려우면 이름을 아이콘 아래로 옮긴다. 그래도 부족하거나 항목이 하나면 한 줄에 하나씩 표시한다. 기기 종류나 고정된 화면 너비로 배치를 결정하지 않는다.
- **회원**은 기록장을 눌러 셀프 운동 기록 목록을 열고 그래프를 눌러 중량이나 인바디 추이를 확인한다. [운동 기록 탭](../../src/app/lib/features/member/records/member_records_screen.dart) 상단에도 같은 모양을 쓴다. 하단 덤벨은 PT 기록으로 연결된다. [내 정보](shortcuts/profile.png)의 수업 영상, 받은 안내, 자주 묻는 질문, 설정도 같은 격자를 쓴다.
- **트레이너**는 하단에서 여러 사람을 누르면 회원 관리로 이동하고, 라임색 사람과 목록을 누르면 수업을 기록할 회원을 고른다. 연필은 미작성 수업, 달력과 체크는 승인 대기 목록, 문서와 돋보기는 AI 검수에 쓴다. AI 검수는 대기가 0건이어도 바로가기에 남는다. 관리자 권한 판정과 이동 경로는 유지했다.
- [하단 탭](../../src/app/lib/core/widgets/app_shell_scaffold.dart)은 선택한 탭만 채워서 표시한다. 예를 들어 대기 120건은 화면에서 99+로 줄이고 읽기 도구에는 120건으로 전달한다. 큰 글자 테스트에서 발견한 로그인 화면 약관 링크의 가로 넘침도 줄바꿈으로 해결했다. 동의 문구와 처리 로직은 유지했다.

| [트레이너 홈](shortcuts/trainer.png) | [검수 0건](shortcuts/single.png) | [관리자 겸임 · 검수 120건](shortcuts/admin.png) | [회원 내 정보](shortcuts/profile.png) |
|---|---|---|---|
| <img src="shortcuts/trainer.png" width="190" alt="회원 선택과 미작성 구분"> | <img src="shortcuts/single.png" width="190" alt="한 줄 전체를 차지하는 AI 검수"> | <img src="shortcuts/admin.png" width="190" alt="검수 건수와 관리자 대시보드"> | <img src="shortcuts/profile.png" width="190" alt="내 정보 바로가기 네 개"> |

## 검증과 재현

[phosphor_icons 3.0.1](https://pub.dev/packages/phosphor_icons/changelog)로 버전을 고정했다. 첫 후보인 phosphor_flutter 2.1.0은 Flutter 3.44에서 IconData 상속 오류로 Android 컴파일에 실패했다. 호환 패키지로 바꾸고 실제 Android ARM64 릴리스 APK의 글꼴에서 선 14개, 채움 6개, 두 톤 8개의 앞뒤 도형까지 총 36개가 포함된 것을 확인했다.

2026년 12월 16일 별도 복사본에서 빈 테스트 설정과 가상 데이터로 정적 분석 문제 0건, 전체 테스트 472건 통과, Android 디버그와 ARM64 릴리스 빌드 성공을 확인했다. [추가한 화면 테스트 7건](../../src/app/test/features/shortcuts_test.dart)은 실제 앱 라우터를 통한 전환, 권한별 메뉴, 글자 확대, 배지와 읽기용 건수를 확인한다. 예시 이미지에는 실제 회원 정보가 없다.

기존 Android 플러그인의 Kotlin 빌드 방식과 Java 8 대상에 관한 경고가 있었다. 릴리스 빌드는 프로젝트에 설정된 디버그 서명을 쓴 검증용이다. 실기기, 실제 계정, iOS 빌드와 스토어 배포는 검증 범위에 포함하지 않았다.

저장소 루트에서 테스트용 `.env`가 준비된 복사본을 사용한다. 비교용 이미지는 `src/app/build/review` 아래에 생성된다.

```powershell
Set-Location -LiteralPath (Join-Path (git rev-parse --show-toplevel) 'src/app')
flutter pub get --enforce-lockfile
flutter analyze --no-pub
flutter test --no-pub --dart-define=EXPORT_REVIEW=true
flutter build apk --debug --no-pub
flutter build apk --release --target-platform android-arm64 --no-pub
```
