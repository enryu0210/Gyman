# 바로가기와 하단 탭 아이콘 레퍼런스

이 문서는 적용 전 검토 기록이다. 이후 적용된 배치와 검증 결과는 [바로가기 개편 기록](shortcuts.md)에서 확인할 수 있다.

2026년 12월 16일 · 기준 커밋 `9863980` · [회원 홈](after/member.png) · [트레이너 홈](after/trainer.png) · [비교표 크게 보기](icon-reference.svg)

**회원 홈은 두 열을 유지하고, 기록장과 꺾은선 그래프를 먼저 비교해 보는 것을 추천한다.** 트레이너 홈에서는 ‘회원 선택’에 사람과 목록을 쓰고 ‘미작성’에 연필을 남긴다. 지금은 두 곳에 같은 연필이 나온다.

![여섯 기능의 아이콘 세 가지와 회원 바로가기 두 배치, 역할별 하단 메뉴 비교](icon-reference.svg)

연두색 행은 첫 시안 후보이다. 아래 예시는 실제 서비스 화면과 구분하기 위해 Gyman의 기능명으로 재구성했다. 앱 코드와 [현재 디자인 기준](../../DESIGN.md)은 그대로다.

## 먼저 볼 제품 화면

| 공식 자료 | 화면에서 볼 부분 | Gyman에서 시험해 볼 점 |
| --- | --- | --- |
| [Hevy 프로필 원본 화면](https://www.hevyapp.com/wp-content/uploads/track-workouts-featured-image.png) · [운동 기록 안내](https://www.hevyapp.com/features/best-way-to-track-workouts/) | 운동 내역 위에 통계·운동·신체 측정·달력을 두 열로 배치했다. 그래프와 덤벨 같은 작은 아이콘 오른쪽에 이름이 온다. | 회원 바로가기를 비교표 B처럼 가로로 줄였을 때 ‘셀프 운동 기록’이 쉽게 읽히는지 본다. |
| [피터스 강사용 홈 원본 화면](https://start.pters.co.kr/img/pt/pt-m2.webp) · [제품 소개](https://start.pters.co.kr/pt) | 수업표 아래에 아이콘과 한글 이름을 짝지은 탭 다섯 개가 보인다. 선택한 홈과 메뉴에 붙은 알림 점이 구분된다. | 하단 ‘회원’과 ‘회원 선택’은 이름을 유지하고 사람 수와 목록 모양으로 구별한다. 선택 상태와 대기 건수도 따로 표시한다. |
| [Oura Today 상단 바로가기](https://support.ouraring.com/hc/en-us/articles/360058599753-How-to-Use-the-Oura-App#h_01J7KND0JFH6MAYDG21M790FWN) | 상단에서 자주 보는 지표의 값과 이름을 함께 보여준다. 그날 확인할 일도 별도로 제공한다. | ‘AI 검수’ 상시 진입은 유지한다. 처리할 일에는 지금처럼 대기가 있을 때만 같은 문서 모양과 건수를 함께 보여준다. |
| [토스의 아이콘 디자인 설명](https://toss.tech/article/22205) | ‘토스의 아이콘 스타일’ 그림 앞에서 작은 글자 옆에 놓을 아이콘을 기본 도형과 채운 면으로 단순화한 이유를 설명한다. | 작은 탭에서도 형태가 뚜렷한지 본다. 채움은 현재 탭에 한정하고 라임 배경은 주요 행동에 남긴다. |

## 어떤 아이콘을 왜 바꿀까

| 기능 | 비교표의 Phosphor 후보 | 확인할 동작과 이유 |
| --- | --- | --- |
| 셀프 운동 기록 | 기록장 `notebook` | [운동 기록 목록](../../src/app/lib/features/member/self_log/self_log_screen.dart)을 먼저 열고 새 기록은 그 안에서 쓴다. 덤벨은 하단의 PT 기록 탭과 구별하기 위해 남겨 둔다. |
| 변화 추이 | 축이 있는 꺾은선 `chart-line` | [중량과 인바디](../../src/app/lib/features/member/progress/member_progress_screen.dart)를 함께 본다. 체지방률이 내려가는 예도 있어 상승 화살표보다 오르내림을 보여주는 선이 적합하다. |
| 예약 승인 | 달력과 체크 `calendar-check` | 승인 대기 목록을 연다. 체크가 승인 완료로 읽힐 수 있어 ‘예약 승인’과 대기 건수를 함께 확인한다. |
| 미작성 | 메모와 연필 `note-pencil` | 아직 작성하지 않은 수업을 찾는다. 타임라인의 ‘기록 대기’에도 같은 연필을 쓴다. |
| AI 검수 | 문서와 돋보기 `file-magnifying-glass` | 트레이너가 AI 초안을 읽고 승인한다. [처리할 일과 바로가기](../../src/app/lib/features/trainer/home/trainer_home_screen.dart)가 같은 화면을 열기 때문에 같은 모양으로 연결한다. |
| 회원 선택 | 사람 한 명과 목록 `user-list` | [수업 기록을 시작할 회원](../../src/app/lib/features/trainer/shell/trainer_shell.dart)을 고른다. ‘회원’ 탭에는 여러 사람을 쓰고 신규 등록을 연상시키는 더하기 표시는 피한다. |

## 스타일과 배치를 고르는 기준

- **스타일** · [Lucide](https://lucide.dev/contribute/icons/design-principles)는 선과 여백을 비교하기 좋다. [Phosphor](https://github.com/phosphor-icons/core)는 같은 도형에 선, 옅은 면, 채운 면을 제공한다. 바로가기에는 두 톤을, 작은 할 일에는 선을, 선택된 탭에는 채움을 우선 비교한다. 실제 도입 시에는 현재 Material 외곽선 아이콘으로도 같은 의미가 전달되는지 먼저 살핀다.
- **회원** · [현재 바로가기](../../src/app/lib/core/widgets/app_menu_grid.dart)는 44 크기의 바탕에 22 크기의 아이콘을 쓴다. A는 이 바탕에 28 크기를 넣은 예시다. B는 390 너비에서 같은 두 열을 유지하면서 예시 높이를 110에서 62로 줄였다. 수치는 비교용 도안 기준이다. 320 너비와 글자 확대 시 긴 이름이 잘리면 A를 우선한다.
- **트레이너** · ‘미작성 1건’과 ‘회원 선택’을 각각 찾게 해 두 동작을 혼동하는지 확인한다. 관리자 권한이 없으면 바로가기가 ‘AI 검수’ 하나만 남으므로 그 경우에는 한 칸을 가로로 넓힌 예시도 비교할 만하다.
- **검증 범위** · 원본 화면과 코드에서 연결 동작을 확인하고 비교표의 한글, 도형, 배지 배치를 브라우저에서 점검했다. 실제 기기에서의 글자 확대와 사용자 평가는 다음 시안 단계에 남아 있다.

비교표에 사용한 도형은 [Lucide Static 1.92.0](https://www.npmjs.com/package/lucide-static/v/1.92.0)과 [Phosphor Icons Core 2.1.1](https://www.npmjs.com/package/@phosphor-icons/core/v/2.1.1)에서 가져왔다. SVG 안에 해당 도형의 ISC·MIT 고지를 포함했다. 외부 제품 화면은 원본으로 연결한다.
