# 외부 AI에 보내는 초안 입력 제한

2026-12-23에 `feature/gemini-helium`에서 `feature/private-ai-inputs`를 분기했다. 모델은 Gemini Helium을 유지한다. [Google의 무료 서비스 조건](https://aistudio.google.com/docs/terms#data-use-unpaid)을 고려해 개인·민감·기밀 정보가 요청에 들어갈 경로를 제거했다.

## 허용 범위

[공통 Gemini 호출 코드](../src/supabase/functions/_shared/gemini.ts)는 서버가 미리 정한 요청 7개 중 하나만 선택한다. 일반 안내용 말투 4개와 메모 질문, 재등록 권유, 코칭 격려가 각각 한 가지다. 안내 유형과 말투에 임의의 문장을 넣으면 네트워크 요청 전에 거절한다. 수업 일시, 남은 수업 횟수와 같은 값으로 외부 요청을 바꾸지 않는다.

Google API에는 서버의 API 인증 헤더, 모델명과 생성 설정, 고정된 공통 지침과 문장 작성 요청이 전달된다. 회원·트레이너의 계정 식별자, 로그인 토큰, 연락처, 이름, 예약, 운동 기록, 인바디, 체형 설명, 프롬프트를 포함할 수 있는 자유 입력, 영상과 메모는 보내지 않는다. 무료·유료 구분에 의존하지 않으므로 요금제나 회원 동의 상태가 바뀌어도 동일하다.

예를 들어 오전 11시 25분과 오후 4시 25분에 각각 수업이 있는 두 사람이 있다. 두 안내 모두 말투를 **짧게**로 고르면 외부에는 “질문을 환영하는 짧은 한 문장을 작성하세요.”라는 동일한 요청을 보낸다. 응답이 “편하게 물어보세요.”라면 Gyman 서버가 **한별님, 내일 11:25에 수업이 예정되어 있어요. 편하게 물어보세요.**와 같이 조립한다.

## 기능별 처리

| 기능 | Gemini가 작성하는 문구 | Gyman 서버에서만 처리하는 내용 |
|---|---|---|
| [회원 안내](../src/supabase/functions/generate-message-draft/index.ts) | 선택한 말투의 문의 안내 | 이름, 검증한 예약 시각, 해당 유형에 필요한 잔여 횟수 또는 만료 예정일을 반영한다. |
| [트레이너 메모](../src/supabase/functions/generate-memo-draft/index.ts) | 지난 수업을 돌아볼 공통 질문 | 종목과 확인 질문을 구분하고 민감정보 동의가 있으면 한글 컨디션, 통증·특이사항, 다음 수업 메모를 추가한다. 트레이너만 읽는다. |
| [재등록 멘트](../src/supabase/functions/generate-renewal-pitch/index.ts) | 다음 운동 계획과 수업 연장을 상의하는 문장 | 실제 참여와 잔여 횟수, 가장 큰 종목별 중량 향상을 반영한다. 민감정보 동의가 있으면 인바디 항목별 건수만 확인한다. 수치나 측정일은 가져오지 않는다. |
| [코칭 가이드](../src/supabase/functions/generate-coaching-draft/coaching_guide.ts) | 함께 자세를 확인하자는 격려 | 최근 종목에 민감정보 동의가 있는 경우만 영상 코멘트, 체형 공개 설명과 관련 규칙을 조합하고 마지막에 안전 안내를 붙인다. 개인별 운동을 외부 모델이 추론하지 않는다. |

기존 담당자 확인, 회원의 AI 사용 거부, 민감정보 동의, 트레이너 검수와 발송 절차를 유지한다. 검수할 초안에는 담당 회원의 실제 정보가 포함될 수 있다. [0067 이후](ai_record_retention.md)에는 고정 문구도 입력 사본으로 남기지 않는다. `ai_prompt_snapshot`은 구버전 요청을 받기 위해 남긴 빈 열이다.

[개인정보 처리방침 초안](../src/app/lib/features/legal/legal_content.dart) 5~7항과 회원 설정, 트레이너 등록·수정·생성 화면에 처리 범위를 반영했다. 처리방침 버전은 2026-12-23으로 변경했고 이용약관과 선택 민감정보 동의 버전은 유지했다. 정식 배포 전 처리방침의 법무 검토는 별도 과제다.

## 검증 방법

1. `node --experimental-strip-types --test src/supabase/tests/gemini_test.ts src/supabase/functions/generate-memo-draft/condition_text_test.ts src/supabase/functions/generate-coaching-draft/coaching_guide_test.ts`를 실행한다. [요청 검사](../src/supabase/tests/gemini_test.ts)는 허용하지 않은 종류, 추가 입력 필드, 실제 요청과 감사 기록 일치, 추론 제외와 통신 오류를 확인한다.
2. [웹 테스트 도구](../src/app/tool/web_supabase_check.ps1)의 격리 프로젝트 준비 절차를 따른다. [웹 모델 대역](../src/supabase/tests/web_gemini_model.ts)은 서버의 요청 목록과 독립된 기대값으로 URL, 헤더, 직렬화한 본문 전체를 대조한다. 로컬 인증과 DB 요청만 통과시키고 Google로 나가는 요청은 가상 응답으로 대체한다.
3. [회원 안내·코칭 검사](../src/app/test/features/ai_guidance_web_check.dart)와 [메모 검사](../src/app/test/features/condition_web_check.dart)에서 가상 전화번호, 이메일, 통증 기록, 회원 이름이 들어간 종목명, 신체 측정값, 영상과 비공개 메모를 사용한다. 서로 다른 회원의 같은 종류·말투별 외부 입력이 동일한지 서버에서 대조한다.
4. `flutter test --platform chrome test/web_p0.dart`에서 [회원 설정과 처리방침, 검수 화면](../src/app/test/features/ai_guidance_test.dart)을 확인한다. 회원의 동의·거부 두 상태에서 폭 320 화면의 설명과 스위치 표시를 함께 검증한다.

## 2026-12-23 결과

- Chromium 화면 79개, Flutter 전체 515개와 서버 테스트 17개가 통과했다. 화면 검사는 전체 테스트와 일부 중복된다. 앱 정적 분석 지적은 0건이고 웹 릴리스 빌드도 성공했다.
- 로컬 Supabase와 Chromium의 통합 검사가 2회 통과했다. 가상 회원을 사용해 일반·전날 안내 8건, 메모 6건, 재등록 4건, 코칭 4건을 만들었다. 독립적으로 정한 요청과 다른 내용은 없었다. 안내 16건의 입력 기록도 각 유형별로 동일했다. 트레이너 메모에는 별도 입력 기록을 저장하지 않는다.
- 외부 모델 호출은 가상 응답으로 대체했다. 실제 Google API에 회원 자료를 보내거나 실제 회원에게 안내를 발송하지 않았다. 실기기, TestFlight, 공개 웹 배포는 진행하지 않았다.
- 개발 서버 `gyman-dev`에 회원 안내 버전 10, 메모 버전 7, 재등록 버전 6, 코칭 버전 5를 배포했다. 네 함수의 인증이 유지되고 다시 내려받은 각 함수와 공통 모듈의 소스가 일치함을 확인했다. 서버의 입력 제한은 구버전 클라이언트 호출에도 적용된다. 변경된 화면과 처리방침은 새 앱 빌드에 포함된다.
- 후속 작업에서 [AI 기록 보관 기간과 동의 변경 후 처리](sensitive_consent.md)를 점검했다. 이후 [입력 사본 4건과 만료 기록을 정리](ai_record_retention.md)했다.
