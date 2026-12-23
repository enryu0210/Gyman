# Gemini Helium 적용과 웹 검증

> 2026-12-23 후속 [무료 등급 및 실응답 확인](gemini_free_trial_2026-12-23.md)에서 AI Studio의 프로젝트 한도와 Helium 실제 응답 4건을 확인했다. 아래 서버 연동 검사와 구분한다.

> 2026-12-23 후속 [웹 베타 통합 결과](web_beta_integration.md)에 P0·P1 구현, 격리 웹 검증과 보류 범위를 정리했다. 아래는 통합 전 기록이다.

> 후속 [외부 AI 입력 제한](private_ai_inputs.md)에서 모델은 유지하고 전송 항목과 검증 방법을 변경했다. 아래 함수 버전은 모델 교체 당시의 기록이다.

2026-12-23에 `feature/ai-guidance-web-check`에서 `feature/gemini-helium`을 분기했다. 기존 코드와 개발 서버의 `LLM_MODEL`은 `gemini-3.5-flash`였다.

## 선택 기준

Google은 [12월 18일 출시 기록](https://aistudio.google.com/docs/changelog#12-18-2026)에서 `gemini-helium`의 정식 출시와 `generateContent` 지원을 안내했다. [공식 요금표](https://aistudio.google.com/docs/pricing#gemini-helium)에서 무료 등급의 텍스트 입력과 출력을 지원한다. 짧은 한국어 안내와 메모 초안에는 [최소 추론 단계](https://aistudio.google.com/docs/thinking#thinking-levels)를 적용했다.

- **요금**은 Google 프로젝트의 결제 등급과 한도에 따라 달라진다. 무료 모델 선택만으로 기존 유료 프로젝트가 무료 등급으로 전환되지는 않는다. [Google AI Studio의 요청 한도](https://aistudio.google.com/rate-limit)와 [결제 설정](https://aistudio.google.com/docs/billing)을 확인할 수 있다. 이번 작업에서는 결제 설정과 앱의 일일 사용 한도를 변경하지 않았다.
- **자료 보호**를 위해 무료 등급 검증에는 가상 회원 자료만 사용한다. [Google의 무료 서비스 조건](https://aistudio.google.com/docs/terms#data-use-unpaid)은 개인·민감·기밀 정보의 제출을 금지한다. 이름 치환이나 앱의 동의 확인만으로 모든 자료가 익명화되지는 않는다. 예를 들어 이름이 없는 통증 메모나 체성분 기록에도 민감정보가 포함될 수 있다. 실회원 사용 전에는 입력 항목과 서비스 등급을 별도로 검토해야 한다.

## 구현

[공통 모듈](../src/supabase/functions/_shared/gemini.ts)에서 모델 선택, 요청 설정과 응답 처리를 관리한다. 서버에 `LLM_MODEL`이 있으면 공백을 제거해 우선 사용한다. 설정이 없거나 비어 있으면 `gemini-helium`을 사용한다. 앱에서 API 키를 다루지 않으며 DB 변경은 없다.

1. 회원 안내, 트레이너 메모, 재등록 멘트, 코칭 가이드에서 기존 동의·담당자 확인과 자료 선별을 거쳐 같은 모듈을 호출한다.
2. [Helium 이전 가이드](https://aistudio.google.com/docs/whats-new-gemini-helium)와 [REST 규격](https://aistudio.google.com/api-reference/generate-content)에 따라 온도와 추론 토큰 수 지정을 제거했다. `thinkingLevel=MINIMAL`, `includeThoughts=false`로 요청하고 출력 한도 1,024토큰을 유지한다. API 키는 요청 헤더로 전달한다.
3. 정상 종료한 결과에서 추론 조각을 제외한 본문만 저장한다. 중간에 잘리거나 차단된 결과, 빈 응답은 저장하지 않는다. 30초 안에 응답을 받지 못하거나 사용 한도를 넘으면 기존 수동 작성 안내를 사용한다. 자동 재호출이나 다른 모델로의 전환은 없다.
4. 공통 모듈을 바꾸면 네 함수를 모두 다시 배포한다. 실제 모델 변경 때는 코드 기본값과 개발 서버의 기존 `LLM_MODEL` 설정을 함께 확인한다. [함수 배포 안내](../src/supabase/functions/README.md)

## 개발 서버 적용

`gyman-dev`에 네 함수와 공통 모듈을 배포한 뒤 `LLM_MODEL`을 `gemini-helium`으로 설정했다. 배포본을 다시 내려받아 각 함수와 공통 모듈의 소스가 일치하고 인증 검사가 유지되는지 확인했다. 서버의 실제 모델 설정과 Google의 모델 조회 성공 응답도 확인했다. 확인에 사용한 임시 함수는 삭제했다.

| 기능 | 서버 함수 | 적용 버전 |
|---|---|---|
| 회원 안내 | `generate-message-draft` | 9 |
| 트레이너 메모 | `generate-memo-draft` | 6 |
| 재등록 멘트 | `generate-renewal-pitch` | 5 |
| 코칭 가이드 | `generate-coaching-draft` | 4 |

## 검증 방법과 범위

- [공통 모듈 검사](../src/supabase/tests/gemini_test.ts) 6개, 컨디션 한글화 4개, 코칭 입력 5개가 통과했다. 기본값·개별 설정, 추론 제외, 응답 중단, 빈 본문, 한도 초과와 통신 예외를 확인했다.
- [격리 웹 테스트](ai_guidance_web_check.md)의 준비 절차를 사용한다. [테스트 도구](../src/app/tool/web_supabase_check.ps1)가 격리 프로젝트에만 [가상 모델](../src/supabase/tests/web_gemini_model.ts)을 설치한다. Chromium에서 실제 로컬 인증·함수·DB를 사용하고 Gemini 주소와 헤더, 추론 설정 및 프롬프트를 확인한 뒤 고정된 문장을 반환한다.
- 일반 안내 2건, 메모 3건, 재등록 2건, 코칭 2건이 모두 새 모델로 기록됐다. 일반 안내를 취소하고 재등록 초안은 수정 후 발송했다. 회원의 조회 범위와 가입부터 탈퇴까지의 통합 검사, 앱 정적 분석을 통과했다.
- 실제 Google API에는 서버 키로 [모델 정보](https://aistudio.google.com/api-reference/models)만 조회했다. 요금이 발생할 수 있는 실제 텍스트 생성과 회원 자료 전송은 하지 않았다. 따라서 실제 문장 품질과 계정별 잔여 무료 한도는 확인하지 않았다.
