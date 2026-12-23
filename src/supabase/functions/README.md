# Supabase Edge Functions — 배포 파이프라인

> Gyman 의 서버 사이드 로직(특히 **외부 LLM API 호출**)을 담는 곳.
> AI 안내 메시지(AI-B)/메모 초안(AI-C) 생성은 **반드시 여기서** 처리한다 —
> LLM API 키를 클라이언트(Flutter)에 두면 안 되기 때문(CLAUDE.md 보안, develop_plan §6).
> Flutter 는 `supabase.functions.invoke('함수명')` 로 호출만 한다.

---

## 왜 CLI 인가 (마이그레이션은 SQL Editor 인데)

마이그레이션(`../migrations/`)은 SQL Editor 수동 적용이 1순위지만,
Edge Function 은 **배포(deploy)** 가 필요해 Supabase CLI 가 필수다.
설치 없이 `npx supabase` 로 쓴다 (검증 버전: **2.101.0**, 글로벌 설치 불필요).

> ⚠️ 경로 주의: CLI 는 `src/supabase/config.toml` 기준으로 동작한다.
> 모든 명령은 **`src/` 디렉토리에서** 실행하거나 `--workdir src` 를 붙인다.

---

## 최초 1회 셋업 (사용자 인증 필요 — 대화형)

아래 두 단계는 **본인 Supabase 계정 인증**이 필요해 직접 실행해야 한다.
Claude Code 프롬프트에서 `!` 를 앞에 붙이면 이 세션에서 바로 실행된다.

```bash
# 1) 로그인 (브라우저 인증 또는 access token)
!cd src && npx supabase login

# 2) 원격 프로젝트 연결 (project ref = 대시보드 URL https://<ref>.supabase.co 의 <ref>)
#    실행하면 DB 비밀번호를 물어볼 수 있음.
!cd src && npx supabase link --project-ref <your-project-ref>
```

`link` 가 성공하면 `src/supabase/.temp/` 에 연결 정보가 캐시된다(gitignore 처리됨).

---

## 시크릿(LLM 키 등) 설정 — 서버에만 저장

키는 **레포에 절대 커밋하지 않는다.** 원격 프로젝트의 시크릿 저장소에만 넣는다.

공급자: **Google Gemini API**(호스팅+키 → Edge Function 적합). 키는 Google AI Studio 발급.

```bash
# 필수: Gemini API 키
!cd src && npx supabase secrets set LLM_API_KEY=<gemini-api-key>

# 모델을 지정하지 않으면 공통 기본값을 쓴다.
!cd src && npx supabase secrets set LLM_MODEL=gemini-helium

# 현재 등록된 시크릿 목록(값은 안 보임)
!cd src && npx supabase secrets list
```

0073 [센터 AI 사용량](../../../docs/center_ai_usage.md)을 먼저 적용한 뒤 공용 생성 모듈을 사용하는 함수 네 개를 배포한다.

0072부터 [공용 한도](../../../docs/shared_ai_quota.md)를 DB에서 관리한다. 모델을 바꾸기 전에 프로젝트의 분당·일일 제한도 확인한다.

기본 모델은 [Gemini Helium](https://aistudio.google.com/docs/models/gemini-helium)이다. 이미 `LLM_MODEL`이 설정된 프로젝트는 서버 설정을 우선한다. [공통 모듈](./_shared/gemini.ts)을 바꾸면 안내·메모·재등록·코칭 함수 4개를 각각 재배포한다.

무료 등급은 가상 자료로만 검증한다. [Google 무료 서비스 조건](https://aistudio.google.com/docs/terms#data-use-unpaid)에 따라 민감정보·개인정보·기밀 정보를 보내지 않는다. 이름 치환만으로 모든 입력이 익명화되지는 않는다. [변경 내역과 검증 절차](../../../docs/gemini_helium.md)

---

## 배포 & 검증 (health 함수)

`health` 는 파이프라인이 살아있는지 확인하는 최소 함수다.

```bash
# 배포
!cd src && npx supabase functions deploy health

# 호출 (verify_jwt=false 라 anon 키만으로 호출 가능)
#   <ref>, <anon-key> 는 .env 의 SUPABASE_URL / SUPABASE_ANON_KEY 와 동일
curl -i "https://<ref>.supabase.co/functions/v1/health" \
  -H "Authorization: Bearer <anon-key>"
```

정상 응답 예:

```json
{ "status": "ok", "time": "2026-05-29T...Z", "llmKeyConfigured": false }
```

- `status: ok` → 배포·호출 OK
- `llmKeyConfigured` → `LLM_API_KEY` 시크릿을 set 한 뒤 다시 호출하면 `true` → 시크릿 주입 OK

---

## 새 함수 추가 워크플로

```bash
!cd src && npx supabase functions new <function-name>   # functions/<name>/index.ts 생성
# 코드 작성 후
!cd src && npx supabase functions deploy <function-name>
```

- **인증 정책:** 회원 데이터를 다루는 함수(AI-B/AI-C)는 `verify_jwt` 기본값(true) 유지 →
  인증된 트레이너만 호출. `config.toml` 의 `[functions.<name>]` 에서 함수별 조정.
- **[외부 AI 입력 제한](../../../docs/private_ai_inputs.md)**은 모든 요금제에 적용된다. `generateDraftText`에는 고정 요청의 종류와 서버 설정만 전달한다. 이름·운동 기록·건강정보 등 회원별 자료는 모델 호출이 끝난 뒤 내부에서 결합한다.

---

## 함수 목록

| 함수 | 인증 | 역할 |
|------|------|------|
| `health` | verify_jwt=false | 배포/호출/시크릿 주입 검증 |
| `generate-message-draft` | verify_jwt=true | AI-B 회원 안내 메시지 초안 생성(1.9/1.11). 동의 확인 + 고정 입력 제한 + 일일 한도 + 장애 폴백 → `outgoing_notifications` draft 적재 |
| `generate-memo-draft` | verify_jwt=true | AI-C 트레이너 전용 메모 초안 생성(1.10/1.11). 최근 done 수업 기록 기반 + 동일 가드 → `member_notes` source='ai_draft' 적재(회원 차단) |
| `generate-renewal-pitch` | verify_jwt=true | 재등록 권유 멘트 초안. 진척 근거 없으면 `no_progress_data` 차단 → `outgoing_notifications` draft |
| `generate-coaching-draft` | verify_jwt=true | 공통 격려 문장과 공개 가능한 자료를 `coaching_guide.ts`에서 결합한다. 근거가 없으면 `no_coaching_data`로 차단한다. |

### generate-message-draft 배포 & 사전 조건

```bash
# 0073까지 적용하고 서버에 LLM_API_KEY를 설정한다.
!cd src && npx supabase functions deploy generate-message-draft
```

호출(앱에서 `supabase.functions.invoke('generate-message-draft', body: {...})`):

```jsonc
// 요청
{ "memberId": "<member_profiles.id>", "triggerType": "renewal_five_left", "tone": "친근하게" }
// 성공
{ "ok": true, "draftId": "...", "content": "...", "fallback": false, "reused": false }
// 한도 소진 시 fallback이 true다. 처리 중인 동일 요청은 duplicate_request로 안내한다.
{ "ok": false, "code": "llm_failed", "message": "..." }
```

---

## 로컬 실행(선택)

Docker 가 있으면 로컬에서 함수를 띄워볼 수 있다.

```bash
!cd src && npx supabase functions serve health --env-file ./supabase/functions/.env.local
```

- 로컬 시크릿은 `functions/.env.local` 에 두면 gitignore 됨(절대 커밋 금지).
