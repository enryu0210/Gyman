# GYMAN 트레이너의 하루

2026년 12월 23일 개정판이다. 기존 재등록 상담 뒤에 대화 예시와 제안 문구 작성 화면을 두 쪽 추가해 총 24쪽이다. 트레이너에게 전달할 때는 아래 파일 중 하나를 고르면 된다.

- [공유용 PDF](GYMAN_트레이너의_하루_2026-12-23.pdf)는 2쪽 목차에서 원하는 주제로 이동한다. 10쪽에는 두 번째 스쿼트의 같은 순간을 원본과 관절 표시로 나란히 실었다.
- [장면 비교용 HTML](GYMAN_트레이너의_하루_2026-12-23.html)은 10쪽의 시간 버튼으로 세 장면을 바꿔 보고 사진을 눌러 확대할 수 있다. 웹 시제품의 결과 화면을 담은 단일 파일이다. 별도 서버 연결이나 영상 전송이 필요 없다. 새 영상을 직접 분석하려면 [스쿼트 웹 시제품](../squat_web_prototype.md)을 사용한다.

## 무엇이 달라졌나

| 쪽 | 설명과 근거 |
|---|---|
| 1~9 | [통합 화면](../screenshots/2026-12-23-integrated/README.md)과 대조해 일정, 예약 승인, 남은 수업 수, 직전 기록 비교를 소개한다. 비공개 메모와 검토한 뒤 공유하는 체형 설명을 구분하고 수업 영상의 코멘트와 개인 운동 기록을 설명한다. |
| 10~11 | [스쿼트 시제품](../squat_web_prototype.md)의 13초짜리 [공개 예시 영상](https://github.com/tensorflow/tfjs-models/blob/master/pose-detection/test_data/pose_squats.mp4)에서 2.10초, 6.85초, 12.05초 장면을 캡처했다. [원본 출처](https://github.com/tensorflow/tfjs-models/blob/master/pose-detection/src/blazepose_tfjs/blazepose_test.ts)는 [Pexels의 스쿼트 영상](https://www.pexels.com/video/woman-doing-squats-4838220/)이다. 각 시각의 원본과 뼈대 표시를 비교하고, 목록에서 자세를 확인하거나 사진으로 저장하는 방법을 담았다. 마지막 장면은 올라오는 중에 끝난다. 후보 수를 운동 완료 횟수로 세지 않는다. |
| 12~14 | [재등록 알림 기준](../../src/app/lib/domain/renewal_calculator.dart)에 따라 절반 사용, 5회 이하, 만료 임박 시점별 대화 예시를 담았다. [실제 초안 생성 화면](../screenshots/2026-12-23-integrated/02-trainer/04c-pitch.png)과 [검토·보관·발송 과정](../../src/app/lib/features/trainer/ai_review/renewal_pitch_dialog.dart)을 소개한다. 15kg 증가와 4주 연장 제안은 트레이너가 다듬는 상담 예시다. |
| 15~18 | [전날 안내 갱신](../pre_session_notices.md), [공용 AI 한도와 중복 방지](../shared_ai_quota.md), 건강정보 동의와 [별도 초안 원본 및 요청 기록 파기](../ai_record_retention.md), 인계 후 새 담당자의 검토를 설명한다. 16쪽은 현재 설정의 한도 예시와 [재등록 기본 문구](../../src/supabase/functions/_shared/ai_quota.ts)를 사용했다. |
| 19~21 | 수업료와 판매 인센티브 확인, 센터 답변, 미수금과 월별 손익을 설명한다. 20쪽의 100만 원 중 60만 원 납부 예시는 [분할 결제 화면](../screenshots/2026-12-23-integrated/13-payments/02-member.png) 기준이다. |
| 22~23 | [센터 AI 사용량](../center_ai_usage.md)의 [검증용 예시](../../src/app/test/features/center_ai_usage_test.dart)는 AI 요청 시도 14회, 저장한 AI 초안 13건, 기본 문구 4건이다. 대체율은 4 ÷ 17로 약 23.5%다. 별도 [7일 측정 화면](../screenshots/2026-12-23-integrated/pilot.html)에는 5건 중 당일 기록 4건, 입력 시간 45·50·70·90초를 넣어 80%와 60초를 확인했다. 모두 가상 예시다. |
| 24 | [수업 관리와 센터 운영의 웹 통합 검증](../web_beta_integration.md), 별도 웹 시제품, 공개와 센터 시범 운영 준비를 구분했다. 실제 센터 초대나 회원 대상 배포는 하지 않았다. |

## 제작과 확인

[앱 로고](../../src/app/assets/brand/icon_ios.png)와 [Pretendard 글꼴](../../src/app/assets/fonts/OFL.txt)을 사용했다. 웹 문서에는 필요한 글자를 별도 이름의 글꼴로 묶고 라이선스를 포함했다. 통합 화면 20장, 스쿼트 원본과 관절 표시 화면 6장, 최저점 목록과 그래프 1장, 측정 예시 1장으로 구성했다. 표지에는 본문 화면 2장을 다시 배치했다.

Chromium에서 같은 HTML을 인쇄하고 Poppler로 PDF 전체를 확인했다. 목차와 페이지 이동, 한글 표시, 320·360·390·1280픽셀 너비에서의 화면 전환·확대·닫기와 외부 요청 여부를 점검했다. 보고서에 실제 회원 자료나 로그인 정보는 포함하지 않았다.

다음에는 트레이너가 직접 고른 최저점과 시제품이 찾은 장면을 여러 영상에서 대조하고, 센터 시범 운영을 시작하면 수업 기록 시간과 기본 문구 사용 비율을 함께 확인하는 것을 제안한다.
