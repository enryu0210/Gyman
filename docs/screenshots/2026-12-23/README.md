# Gyman 화면 기록 · 2026년 12월 23일

[새 화면 17장](index.html#updates) · [수업 흐름 8장](index.html#tour) · [전체 73장](index.html#all) · [12월 16일 기록](../2026-12-16/README.md)

기존 56개 화면을 같은 파일명으로 다시 촬영하고 17개 화면을 추가했다. 로컬에서 [갤러리](index.html)를 열면 새 화면부터 볼 수 있다. 예를 들어 ‘재동의’를 검색하면 철회 후 설정 화면과 재동의 확인창을 나란히 볼 수 있다. 이미지를 누르면 확대되고 좌우 방향키로 이동할 수 있다. GitHub에서는 아래 그림이나 역할별 목록을 누르면 원본이 열린다.

| 인수인계 확인 | 회원에게 공개한 체형 설명 | 건강정보 동의 철회 | AI 기록 보관 기간 |
|---|---|---|---|
| [<img src="04-admin/05-transfer.png" width="175" alt="인수인계 확인">](04-admin/05-transfer.png) | [<img src="03-member/01c-condition.png" width="175" alt="회원에게 공개한 체형 설명">](03-member/01c-condition.png) | [<img src="03-member/14d-withdraw.png" width="175" alt="건강정보 동의 철회">](03-member/14d-withdraw.png) | [<img src="01-access/06c-ai-retention.png" width="175" alt="AI 기록 보관 기간">](01-access/06c-ai-retention.png) |

## 이번에 담은 변경 사항

- 센터 관리자가 담당자를 바꿀 때 승계되는 정보와 제외되는 정보를 확인하고 변경 이력을 조회하는 과정을 담았다. 전체 문의와 탈퇴 사유는 별도의 서비스 운영자 화면으로 분리했다. 실제 계정의 권한을 변경하지 않았다.
- 트레이너의 요일별 휴게 시간, 날짜별 휴무, 전날 자동 안내 검수, 미동의 회원의 입력 제한을 추가했다. 기존 [전용 메모](02-trainer/14-notes.png)에서는 영문 컨디션이 한글로 표시되는 모습을 볼 수 있다.
- 회원이 공개된 체형 설명을 확인하는 화면과 건강정보 동의, 철회, 재동의 상태를 담았다. [개인정보 처리방침](01-access/06c-ai-retention.png)에서 AI 초안 원본과 호출 로그의 30일 보관 기준을, [탈퇴 안내](03-member/16-delete.png)에서 탈퇴할 때 함께 지우는 기록을 확인할 수 있다.
- 이번 기록은 앱 화면을 기준으로 한다. [기존 사업성 평가와 손익 계산](../2026-12-16/business.html)은 12월 16일 자료로 유지했다.

## 촬영 기준과 검증

- 앱 코드 기준은 `531027a`다. [실제 앱](../../../src/app/lib/main.dart)의 테마와 라우터를 Flutter 테스트 엔진에서 실행했다. 390 × 844 화면을 3배로 렌더링해 1170 × 2532 PNG로 저장했다. 기기별 상태 표시줄, 안전 영역, 시스템 키보드는 포함하지 않았다.
- 회원, 문의, 수업, 계약, 운동 기록과 매출은 가상 데이터다. 시나리오별로 상태를 따로 구성했다. 인수인계 확정, 동의 철회, 계정 삭제나 AI 전송을 실제로 실행하지 않았다.
- [촬영용 데이터](../../../src/app/test/features/gallery/role_data.dart)에서 회원의 동의 상태와 운영자 권한을 구분했다. [가상 일정](../../../src/app/test/features/gallery/trainer_data.dart)은 12월 23일이 포함된 주간을 기준으로 구성했다. [일반 테스트](../../../src/app/test/features/redesign_samples.dart)의 기본 날짜는 유지했다. [새 수업 기록](02-trainer/15b-new-log.png)은 입력란에 촬영 시각이 표시되므로 다시 촬영하면 시각이 달라진다.
- [기존 시나리오](../../../src/app/test/features/gallery/export.dart) 28개와 [추가 시나리오](../../../src/app/test/features/gallery/updates.dart) 9개를 실행했다. 캡처 전에 동의함·철회함이 각각 표시되는지 확인한다. 웹 테스트 85개와 일반 테스트 521개가 통과했고 정적 분석에서 문제가 발견되지 않았다.
- 원본 파일 73장의 규격과 중복 여부, 기존 56개 경로의 누락 여부를 검사했다. Chromium 너비 390px와 1280px에서 전체 이미지 로딩, 역할별 개수, 검색, 확대, 원본 연결과 방향키 이동을 검증했다.

## 다시 캡처하기

개인 설정을 제외하고 테스트용 자산을 준비한 앱 사본의 루트에서 실행한다. [캡처 도구](../../../src/app/test/features/gallery/capture.dart)는 `build/gallery`에 같은 이름으로 덮어쓴다. 다음 촬영 때는 예시 날짜와 휴무일을 촬영 주간에 맞추고 새 날짜 폴더에 검토한 원본과 목록을 함께 보관한다.

```powershell
flutter pub get --enforce-lockfile
flutter test --no-pub test/features/gallery/export.dart
```

## 계정 8장

1. [로그인과 소셜 로그인](01-access/01-login.png)
2. [회원가입과 동의](01-access/02-signup.png)
3. [초대 코드 연결과 건강정보 선택 동의](01-access/03-invitation.png)
4. [비밀번호 재설정](01-access/04-password.png)
5. [이용약관](01-access/05-terms.png)
6. [개인정보 처리방침](01-access/06-privacy.png)
7. [건강정보 동의와 철회 안내](01-access/06b-health-policy.png)
8. [AI 기록 30일 보관과 탈퇴 시 파기](01-access/06c-ai-retention.png)

## 트레이너 32장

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
16. [건강정보 미동의 회원의 입력 제한](02-trainer/11b-no-consent.png)
17. [PT 계약 등록](02-trainer/12-contract.png)
18. [체형 특이사항과 코칭](02-trainer/13-coaching.png)
19. [AI 안내 유형과 말투 선택](02-trainer/13b-compose.png)
20. [트레이너 전용 메모와 AI 컨디션 한글 표시](02-trainer/14-notes.png)
21. [셀프 운동과 최근 수업](02-trainer/15-history.png)
22. [새 수업 기록](02-trainer/15b-new-log.png)
23. [직전 수업 복사](02-trainer/15c-copy-record.png)
24. [직전 세트와 현재 기록 비교](02-trainer/16-sets.png)
25. [AI 검수 대기와 승인 목록](02-trainer/17-review.png)
26. [안내 초안 검토와 수정](02-trainer/18-draft.png)
27. [수업 전날 자동 안내 검수와 발송](02-trainer/18b-reminder.png)
28. [회원별 채팅 목록](02-trainer/19-chat.png)
29. [트레이너 설정](02-trainer/20-settings.png)
30. [근무표 변경](02-trainer/21-edit-hours.png)
31. [요일별 휴게 시간 설정](02-trainer/21b-rest.png)
32. [날짜별 휴무 관리](02-trainer/22-days-off.png)

## 회원 25장

1. [다음 수업과 주간 운동](03-member/01-home.png)
2. [최근 변화와 바로가기](03-member/01b-shortcuts.png)
3. [트레이너가 공유한 체형 설명](03-member/01c-condition.png)
4. [출석 달력과 예정 수업](03-member/02-attendance.png)
5. [내 예약](03-member/03-bookings.png)
6. [예약 가능한 50분 수업 선택](03-member/04-request.png)
7. [내 운동 기록](03-member/05-records.png)
8. [세트별 중량과 반복 횟수](03-member/05b-detail.png)
9. [종목별 최고 중량 추이](03-member/06-progress.png)
10. [인바디 변화 추이](03-member/06b-body.png)
11. [셀프 운동 목록](03-member/07-self-log.png)
12. [운동과 컨디션 기록](03-member/08-condition.png)
13. [트레이너와 채팅](03-member/09-chat.png)
14. [내 정보와 메뉴](03-member/10-profile.png)
15. [받은 안내와 코칭 가이드](03-member/11-notices.png)
16. [수업 영상 목록](03-member/12-videos.png)
17. [자주 묻는 질문](03-member/13-faq.png)
18. [수업 알림과 AI 사용 동의](03-member/14-settings.png)
19. [수업 전 알림 시간](03-member/14b-reminder.png)
20. [건강정보 동의 상태와 동의일](03-member/14c-consent.png)
21. [건강정보 동의 철회 확인](03-member/14d-withdraw.png)
22. [철회 상태와 재동의 메뉴](03-member/14e-withdrawn.png)
23. [건강정보 재동의 확인](03-member/14f-reconsent.png)
24. [문의 작성](03-member/15-inquiry.png)
25. [회원 탈퇴와 AI 기록 삭제 안내](03-member/16-delete.png)

## 센터 관리자 6장

1. [매출·노쇼·만료 임박 현황](04-admin/01-dashboard.png)
2. [센터 규정과 FAQ](04-admin/02-center.png)
3. [센터 문의함과 처리 상태](04-admin/03-inbox.png)
4. [회원 인수인계 목록과 잔여 횟수](04-admin/04-handovers.png)
5. [새 담당자 선택과 인수인계 범위 확인](04-admin/05-transfer.png)
6. [담당 트레이너 변경 이력](04-admin/06-history.png)

## 서비스 운영자 2장

1. [전체 문의함과 센터 미확인 문의](05-operator/01-inbox.png)
2. [회원 탈퇴 사유](05-operator/02-reasons.png)
