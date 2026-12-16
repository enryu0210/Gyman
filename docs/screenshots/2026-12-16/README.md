# Gyman 화면 기록 · 2026년 12월 16일

[화면 갤러리](index.html) · [전체 56장](index.html#all) · [사업성 평가와 손익 계산](business.html)

[첫 접속](02-trainer/01-onboarding.png)부터 [예약](03-member/04-request.png), [승인](02-trainer/07b-approval.png), [수업 기록](02-trainer/16-sets.png), [변화 추이](03-member/06-progress.png), [재등록 알림](02-trainer/04b-renewal.png), [검수](02-trainer/18-draft.png), [센터 현황](04-admin/01-dashboard.png)까지 8장으로 먼저 볼 수 있다. 로컬에서 `index.html`을 열면 역할 선택, 검색, 확대, 방향키 이동과 원본 보기를 쓸 수 있다. GitHub에서는 아래 목록에서 원하는 PNG를 연다.

| 회원 예약 | 수업 기록 | 재등록 알림 | 센터 현황 |
|---|---|---|---|
| [<img src="03-member/04-request.png" width="175" alt="회원 예약">](03-member/04-request.png) | [<img src="02-trainer/16-sets.png" width="175" alt="수업 기록">](02-trainer/16-sets.png) | [<img src="02-trainer/04b-renewal.png" width="175" alt="재등록 알림">](02-trainer/04b-renewal.png) | [<img src="04-admin/01-dashboard.png" width="175" alt="센터 현황">](04-admin/01-dashboard.png) |

## 캡처 범위와 한계

- Flutter 테스트 엔진에서 [실제 앱 루트](../../../src/app/lib/main.dart)의 테마·라우터·화면을 실행했다. 390 × 844 논리 픽셀을 3배로 렌더링해 1170 × 2532 PNG로 저장했다. OS 상태 표시줄, 기기별 안전 영역과 시스템 키보드는 포함하지 않았다.
- 인물, 대화, 운동 수치, 계약과 매출은 테스트용이다. 화면마다 다른 상황을 보여 주며 한 사람의 연속된 거래를 재현하지 않는다. 초대 코드 화면의 동의 기록과 실제 인증, AI 생성·전송, 외부 알림, 카메라, 영상 재생, 서버 저장은 실행하지 않았다. 첫 화면을 담은 약관과 정책은 앱 내 초안이다.
- 검사 중 로그인 버튼의 한글이 기본 테스트 글꼴에서 네모로 표시되는 문제를 해결했다. [로그인 버튼](../../../src/app/lib/features/auth/login_screen.dart)에 앱 본문과 같은 한글 서체를 적용하고, [회원 추가](../../../src/app/lib/features/trainer/member/add_member_dialog.dart) 동의 카드가 터치 효과를 가리지 않도록 배경을 같은 층에 그렸다. 가입이나 동의 처리 기준은 유지했다.
- [캡처 시나리오](../../../src/app/test/features/gallery/export.dart) 28개와 일반 테스트 481개가 통과했다. 정적 분석 문제 0건, Android 디버그 빌드 성공을 확인했다. 기존 Android 플러그인과 Java 8 관련 경고가 있었다. 원본 56장의 규격과 중복 여부를 검사했다. 브라우저 너비 390과 1280에서 모든 원본 로딩, 역할별 개수, 검색, 확대 및 키보드 이동을 확인했다.

## 다시 캡처하기

앱 전용 테스트 복사본에 빈 테스트용 `.env`를 두고 아래 명령을 실행한다. 기존 개인 설정은 덮어쓰지 않는다. [캡처 코드](../../../src/app/test/features/gallery/capture.dart)는 앱의 `build/gallery` 아래에만 쓴다. 같은 이름은 덮어쓰므로 새 날짜 폴더에 검토한 결과를 따로 보관한다. 앱의 현재 날짜를 직접 읽는 화면은 실행일에 따라 바뀐다. 예시 일정은 2026년 12월을 기준으로 한다.

```powershell
Set-Location -LiteralPath (Join-Path (git rev-parse --show-toplevel) 'src/app')
flutter pub get --enforce-lockfile
flutter test --no-pub test/features/gallery/export.dart
```

## 계정 6장

1. [로그인과 소셜 로그인](01-access/01-login.png)
2. [회원가입과 동의](01-access/02-signup.png)
3. [초대 코드로 계정 연결](01-access/03-invitation.png)
4. [비밀번호 재설정](01-access/04-password.png)
5. [이용약관](01-access/05-terms.png)
6. [개인정보 처리방침](01-access/06-privacy.png)

## 트레이너 28장

1. [첫 접속과 근무표 등록](02-trainer/01-onboarding.png)
2. [요일별 근무 시간](02-trainer/02-hours.png)
3. [다른 요일에 복사](02-trainer/03-copy.png)
4. [오늘 수업과 처리할 일](02-trainer/04-home.png)
5. [재등록 알림과 바로가기](02-trainer/04b-renewal.png)
6. [AI 재등록 문구 생성 전 확인](02-trainer/04c-pitch.png)
7. [수업 기록할 회원 선택](02-trainer/05-picker.png)
8. [하루 수업 일정](02-trainer/06-calendar.png)
9. [전체 승인 대기](02-trainer/07-requests.png)
10. [일정 변경과 예약 승인](02-trainer/07b-approval.png)
11. [주간 일정](02-trainer/08-week.png)
12. [완료·취소·노쇼 처리](02-trainer/08b-status.png)
13. [회원 목록과 잔여 경고](02-trainer/09-members.png)
14. [회원 추가와 동의 확인](02-trainer/10-add-member.png)
15. [회원 상세와 계약 잔여 횟수](02-trainer/11-detail.png)
16. [PT 계약 등록](02-trainer/12-contract.png)
17. [체형 특이사항과 코칭](02-trainer/13-coaching.png)
18. [AI 안내 유형과 말투 선택](02-trainer/13b-compose.png)
19. [전용 메모와 인바디 측정](02-trainer/14-notes.png)
20. [셀프 운동과 최근 수업](02-trainer/15-history.png)
21. [새 수업 기록](02-trainer/15b-new-log.png)
22. [직전 수업 복사](02-trainer/15c-copy-record.png)
23. [직전 세트와 현재 기록 비교](02-trainer/16-sets.png)
24. [AI 검수 대기와 승인 목록](02-trainer/17-review.png)
25. [안내 초안 검토와 수정](02-trainer/18-draft.png)
26. [회원별 채팅 목록](02-trainer/19-chat.png)
27. [트레이너 설정](02-trainer/20-settings.png)
28. [근무표 변경](02-trainer/21-edit-hours.png)

## 회원 19장

1. [다음 수업과 주간 운동](03-member/01-home.png)
2. [최근 변화와 바로가기](03-member/01b-shortcuts.png)
3. [출석 달력과 예정 수업](03-member/02-attendance.png)
4. [내 예약](03-member/03-bookings.png)
5. [예약 가능한 50분 수업 선택](03-member/04-request.png)
6. [내 운동 기록](03-member/05-records.png)
7. [세트별 중량과 반복 횟수](03-member/05b-detail.png)
8. [종목별 최고 중량 추이](03-member/06-progress.png)
9. [인바디 변화 추이](03-member/06b-body.png)
10. [셀프 운동 목록](03-member/07-self-log.png)
11. [운동과 컨디션 기록](03-member/08-condition.png)
12. [트레이너와 채팅](03-member/09-chat.png)
13. [내 정보와 메뉴](03-member/10-profile.png)
14. [받은 안내와 코칭 가이드](03-member/11-notices.png)
15. [수업 영상 목록](03-member/12-videos.png)
16. [자주 묻는 질문](03-member/13-faq.png)
17. [수업 알림과 AI 사용 동의](03-member/14-settings.png)
18. [수업 전 알림 시간](03-member/14b-reminder.png)
19. [문의 작성](03-member/15-inquiry.png)

## 관리자 3장

1. [매출·노쇼·만료 임박 현황](04-admin/01-dashboard.png)
2. [센터 규정과 FAQ](04-admin/02-center.png)
3. [문의함과 처리 상태](04-admin/03-inbox.png)
