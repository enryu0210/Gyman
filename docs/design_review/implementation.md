# 회원 예약과 트레이너 수업표 개편

2026년 12월 16일 · `design/app-redesign` · [개편 전후 비교](compare.html) · [12월 15일 검토 보고서](README.md)

## 적용한 디자인

[디자인 기준](../../DESIGN.md)에 따라 홈·예약·일정·근무표는 밝은 수업표를 기본으로 하고 기기의 다크 모드도 따른다. 선택한 날짜와 시각은 라임색 배경과 굵은 숫자로 구별하고 시각에는 체크 표시를 더했다. 운동 기록·셀프 운동 기록·변화 추이·트레이너 수업 기록은 차콜 배경을 사용한다. 회원 기록 탭에서 홈으로 돌아오면 원래 테마로 복귀한다.

| 회원 예약 | 트레이너 일정 | 운동 기록 | 변화 추이 |
|---|---|---|---|
| [<img src="after/request.png" width="180" alt="선택한 날짜와 50분 수업 구간">](after/request.png) | [<img src="after/calendar.png" width="180" alt="하루 수업표와 여유 시간">](after/calendar.png) | [<img src="after/sets.png" width="180" alt="직전 세트와 현재 입력">](after/sets.png) | [<img src="after/progress.png" width="180" alt="최근 중량과 추이">](after/progress.png) |

## 사용 흐름

1. **[회원 예약](after/request.png)** — 내 예약에서 새 예약 신청을 열고 날짜를 선택한다. 예를 들어 15시 50분과 16시가 모두 가능하면 바로 옆에서 비교할 수 있다. 15시 50분을 누르면 하단에 선택일과 16시 40분 종료가 표시된다. 구간 이동 버튼은 현재 선택을 유지한다. 날짜나 계약을 바꾸면 시간 선택만 해제하고 메모를 보존한다.
2. **[트레이너 일정](after/calendar.png)** — 주간 날짜를 눌러 하루 일정을 보고 주간 보기로 전체를 확인한다. 전체 승인 대기에서 다른 날짜의 신청에도 바로 접근한다. 선택한 날의 신청은 시간순으로 한 번만 보인다. 수업 사이 70분은 두 수업의 간격이며 근무표와 회원별 조건을 확인한 예약 가능 시간과 다르다.
3. **[회원 홈](after/member.png)** — 수업 시간, 상태와 잔여 횟수를 한 카드에 두고 주간 운동을 바로 아래에 배치했다. 계약이 여러 개면 계약별 내역을 펼칠 수 있다. 내일 신청한 수업도 승인 전에는 대기 상태로 보인다. 오늘 수업을 완료하면 기록 보기로 이동할 수 있다.
4. **[트레이너 홈](after/trainer.png)** — 다음 수업은 회원 이름이 있는 버튼으로 기록한다. 미작성 항목은 오늘 기록할 수업이 한 건이면 곧바로 열고, 여러 건이면 선택한다. 하단 회원 선택은 기존 기록 시작 경로를 유지한다.
5. **[근무 시간](after/hours.png)** — 근무표가 없으면 [첫 설정](after/hours_first.png)에서 요일을 켜고 **저장하고 시작하기**를 누른다. 이후에는 홈 오른쪽 위의 [설정 → 근무 시간](after/trainer_settings.png)에서 변경한다. 두 화면 모두 편집 중인 요일만 펼친다. **다른 요일에 복사**를 누르고 대상 요일을 선택하면 같은 시간이 입력된다. 저장을 눌러야 서버에 반영된다.
6. **[세트 비교](after/sets.png)** — 해당 회원의 최근 수업 20건 안에서 편집 중인 수업보다 앞선 완료 기록 중 운동 종목이 있는 가장 최근 기록을 사용한다. 양쪽에 같은 이름이 한 번씩만 있고 세트 순서가 대응할 때 직전 무게와 횟수를 표시한다. 직접 입력한 값은 자동으로 바꾸지 않는다. 새 수업의 직전 수업 복사도 같은 기준을 사용한다.
7. **[변화 추이](after/progress.png)** — 최근 수치와 단위, 그래프 시작 대비 차이를 구분했다. 중량은 최근 완료 수업 최대 200건을 가져와 시간순으로 표시한다. 기록이 200건을 넘을 때도 최근 수치가 누락되지 않는다.

## 동작과 데이터 범위

- 회원은 계약과 날짜에 해당하는 시작 시각만 조회한다. 조회하지 않은 요일에는 빈자리 여부를 표시하지 않는다. [기존 신청 규칙](../booking_availability.md)과 [중복 방지 규칙](../booking_conflicts.md)을 유지한다. 이번 변경에는 DB 마이그레이션이 없다.
- [공용 날짜 선택](../../src/app/lib/features/booking/booking_week.dart)과 [시작 시각 목록](../../src/app/lib/features/member/booking/available_times.dart)을 분리했다. 회원은 오늘부터 365일 뒤까지 선택할 수 있다. 트레이너 일정은 작년 1월부터 내후년 12월까지 탐색할 수 있고 전체 승인 대기에는 날짜 제한을 두지 않는다.
- 트레이너 홈과 일정은 월요일을 기준으로 주간 데이터를 공유한다. 날짜별로 나눈 뒤 [수업 상태 판정](../../src/app/lib/domain/today_schedule.dart)을 적용한다. 변경 시 열려 있는 주간 목록과 전체 승인 대기를 갱신한다.
- 서버의 수업 시각은 현지 시각의 숫자를 UTC 열에 그대로 저장하는 프로젝트 규칙을 따른다. [비교용 시각](../../src/app/lib/domain/session_time.dart)은 날짜와 시각을 유지한다. 14시 수업은 14시부터 진행 중이고 14시 50분부터 기록 대기다. 다중 시간대 지원으로 확장하지 않았다.

## 검증과 재현

12월 16일 별도 복사본에서 빈 테스트 설정을 사용했다. 첫 화면 개편 시 Flutter 테스트 465건 통과와 Windows 디버그 빌드 성공을 확인했다. 임시 폴더의 증분 빌드 관련 MSBuild 경고가 있었다. [트레이너 첫 근무 설정 추가 후](../booking_availability.md) 전체 테스트 **481건 통과**, 정적 분석 문제 0건, Android 디버그와 ARM64 릴리스 빌드 성공을 확인했다. 실제 계정의 예약 저장, 실기기 키보드와 안전 영역, 스토어 배포는 검증 범위에서 제외했다.

- [예약 및 근무표 테스트](../../src/app/test/features/booking_availability_test.dart)에서 시작 후보 50개, 날짜·계약 전환, 메모 유지, 근무표 복사와 저장 실패를 확인한다.
- [화면 테스트](../../src/app/test/features/redesign_test.dart)는 실제 앱 라우터에 가상 회원과 트레이너 데이터를 연결한다. 하단 탭 이동, 다른 날의 승인 요청 진입, 빈 주에서 오늘로 복귀, 시간 경계, 중복 종목명, 폭 320과 글자 1.4배, 키보드가 열린 상태를 검사한다.
- [첫 근무 설정 테스트](../../src/app/test/features/trainer_hours_setup_test.dart)는 첫 접속부터 저장·재접속·설정 변경까지 확인한다. 전 요일 휴무, 조회와 저장 실패, 저장 도중 계정 전환이나 뒤로 가기도 포함한다. [두 화면 비교](compare.html#setup)에서 첫 설정과 변경 메뉴를 확인할 수 있다.
- 비교 이미지에는 가상 데이터만 사용했다. 기본 화면은 390 × 844 논리 픽셀이다. 상태 표시줄과 기기별 여백은 생략했다. 다크 모드 [예약](after/request_dark.png)과 [일정](after/calendar_dark.png)은 화면 구성만 확인하도록 독립 렌더링했다.

저장소 루트에서 아래 명령을 사용한다. 테스트에는 프로젝트의 Flutter 자산 등록에 맞는 테스트용 `.env`가 필요하다. 실제 설정 파일은 덮어쓰지 않는다. 이미지 출력은 선택 사항이며 `build/review`에 생성된다.

```powershell
Set-Location -LiteralPath (Join-Path (git rev-parse --show-toplevel) 'src/app')
flutter pub get --enforce-lockfile
dart analyze lib test
flutter test --no-pub
flutter test --no-pub --dart-define=EXPORT_REVIEW=true test/features/redesign_test.dart test/features/trainer_hours_setup_test.dart
flutter build windows --debug --no-pub
```

실기기에서는 [예약 시나리오](../e2e_verification_script.md)에 따라 두 회원의 동시 신청, 트레이너 승인, 회원 철회를 확인한다.
