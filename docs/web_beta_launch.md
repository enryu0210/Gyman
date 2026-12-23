# Gyman 개발용 웹 베타 운영 기록

> 후속 배포에서 [AI 빠른 작성](ai_draft_speed.md)과 [센터 파일럿 측정표](center_pilot.md)를 반영했다. 공개 브랜치의 측정표 초기화 보완판은 `7bf2a3c8b3a6ab5c72cf0909e5675fbb9d9b0427`이다. 아래 시간과 함수 버전은 첫 웹 베타 당시의 기록이다.

2026년 12월 23일 · [앱](https://enryu0210.github.io/Gyman/) · [이용 안내](https://enryu0210.github.io/Gyman/support.html) · [이용약관](https://enryu0210.github.io/Gyman/terms.html) · [개인정보 처리방침](https://enryu0210.github.io/Gyman/privacy.html)

**초대받은 테스트 계정과 가상 자료로 웹 베타를 검증한다.** 앱과 안내 문서는 공개 주소에서 열리고, 로그인한 계정의 데이터는 서울 리전의 `gyman-dev`가 처리한다. 실제 센터 초대나 실회원 자료의 등록은 이번 작업 범위에서 제외했다.

## 배포와 로그인

- 소스 작업 브랜치는 `docs/renewal-report`다. GitHub Pages는 `codex/pages`의 루트에서 빌드 결과만 제공한다. 첫 배포 커밋은 `d645a7a6a7fb6216c0f1c22ef5b9a9de16c3b1c5`다. HTTPS와 Pages 빌드 성공, 390px 화면에서 로그인 및 공개 문서 세 건을 확인했다. 과거 화면 갤러리는 촬영 당시 기록으로 남겨 두었다.
- [빌드 스크립트](../src/app/tool/build_web_beta.ps1)는 로컬 개발 설정 파일을 복사하지 않고 공개 프로젝트 주소와 클라이언트 키만 주입한다. [공개 문서 생성기](../src/app/tool/web_documents.dart)는 앱의 본문과 버전, 운영자 정보를 읽는다. 소스 브랜치의 수정만으로 공개본이 바뀌지 않으므로 개정 후 다시 빌드하고 배포한다.
- Supabase의 이메일 확인을 켰다. 복귀 허용 목록은 기존 모바일 `io.supabase.gyman://login-callback`과 웹 `https://enryu0210.github.io/Gyman/`이다. 다른 설정은 유지했다. 공개본의 두 버튼을 각각 눌러 카카오계정 및 Google 로그인 입력란, 요청에 포함된 웹 복귀 주소와 PKCE 확인값을 확인했다. 실제 계정의 인증과 제공자 동의는 진행하지 않았다.
- [격리 메일함 시험](../src/app/test/mailbox_check.dart)은 로컬 인증 서버에서 발행한 가입 메일과 복구 메일을 Mailpit에서 직접 읽었다. 가입 직후에는 세션이 없고, 링크에서 받은 코드로 이메일 확인, 비밀번호 복구 이벤트, 새 비밀번호 저장, 재로그인이 순서대로 성공했다. 브라우저에서는 메일 링크를 요청한 기기와 같은 브라우저에서 열어야 한다. 외부 메일은 발송하지 않았다.
- [Supabase 기본 메일 서비스](https://supabase.com/docs/guides/auth/auth-smtp)는 수신자를 프로젝트 팀으로 제한한다. 실제 센터 초대 전에는 별도 SMTP 발신자와 도메인을 설정하고 수신 허가를 받은 주소로 도착 여부를 확인한다. [복귀 주소 설정](https://supabase.com/docs/guides/auth/redirect-urls)은 변경한 도메인마다 다시 대조한다.
- [GitHub Pages 이용 범위](https://docs.github.com/en/pages/getting-started-with-github-pages/github-pages-limits)에 따라 상용 서비스 운영에는 전용 호스팅을 준비한다. GitHub는 비밀번호 등 민감한 거래에 Pages를 권장하지 않는다. 개발 베타의 인증 요청은 Supabase로 직접 보낸다. [방문 IP 기록](https://docs.github.com/en/pages/getting-started-with-github-pages/what-is-github-pages)은 처리방침에 반영했다.

## 첨부와 회원 탈퇴

[파일 처리](../src/app/lib/core/media/attachment.dart)는 브라우저에서 선택한 파일의 임시 주소를 사용하고, 읽기가 끝나면 해제한다. JPEG·PNG·WebP는 5MB, MP4는 120초와 250MB가 앱 상한이다. 저장소의 프로젝트 전체 상한이 더 낮으면 해당 제한이 먼저 적용된다. 웹 시제품의 스쿼트 분석과 앱의 수업 영상은 별개다.

[Chrome 통합 검사](../src/app/test/features/attachment_web_check.dart)에서 가상 센터의 트레이너가 사진과 2초짜리 단색 영상을 업로드했다. 회원의 사진 다운로드, 서명 주소로 영상 읽기, 1.5초 이동 및 해당 코멘트 조회와 다른 회원의 접근 거부를 확인했다. 시험에는 브라우저의 메모리 파일을 사용했다. 휴대폰 카메라나 실회원 영상은 사용하지 않았다.

- [0074](../src/supabase/migrations/0074_departing_chat_images.sql)는 채팅 사진의 발신자와 저장소 소유자를 확인한다. 탈퇴로 사라지는 대화에서 다른 대화와 공유되지 않은 트레이너 사진만 정리 대상으로 등록한다. 예를 들어 A와 B에게 같은 파일을 보냈다면 A만 탈퇴할 때는 유지한다. B의 마지막 연결도 없어지면 정리한다.
- [탈퇴 함수](../src/supabase/functions/delete-account/index.ts) 6판은 저장소에 남은 대상을 다시 조회한다. 중간에 실패하면 다음 탈퇴 요청에서 이어간다. 첨부 정리가 끝난 뒤에만 인증 계정을 삭제한다. 담당자의 다른 사진, 미전송 파일, 별도 수업 영상·체형 사진을 일괄 삭제하지 않는다. 배포 전 연결이 끊긴 파일과 소유자가 불명확한 파일은 개별 확인 대상이다.
- [0075](../src/supabase/migrations/0075_web_privacy_version.sql)는 이용약관 `2026-12-17`과 처리방침 `2026-12-23.2`를 사용한다. 변경 전에 기존 동의 3건을 확인했다. 새 동의로 대체하지 않았다. 앱은 두 버전 중 하나라도 다르면 문서 확인을 요청한다. 건강정보 선택과 AI 거부는 그대로 둔다. [처리방침 대조 기록](legal_docs_gap_check.md)에 구버전 접근 범위와 장기 보관 기준을 정리했다.

## 실제 AI 초안 검증

가상 센터에서 Flutter 앱의 저장소 코드로 개발 서버 함수를 호출했다. 외부 모델에는 고정 문구만 보냈다. 첫 네 건 중 재등록 한 건이 성공했다. 초기 안내가 생성에 실패했고, 메모와 코칭은 통신 오류로 기록됐다. 두 오류의 상세 원인을 이 로그만으로 구분할 수 없어 [공통 모듈](../src/supabase/functions/_shared/gemini.ts)의 시간 제한을 30초에서 70초로 바꾸고 시간 초과를 별도 코드로 기록한다. 중복 요청 잠금은 90초다. 자동 재시도는 추가하지 않았다.

| 기능 | 성공 시 앱에서 측정한 시간 | 확인한 결과 |
|---|---:|---|
| 회원 안내 | 47.7초 | 검수 후 수정한 문구를 가상 회원이 조회했다. |
| 트레이너 메모 | 15.1초 | 확정 후 담당자에게 보이고 회원의 조회 결과는 비었다. |
| 재등록 | 27.0초 | 첫 시험에서 검수·발송과 회원 조회가 성공했다. |
| 코칭 | 58.7초 | 검수 후 수정한 문구를 가상 회원이 조회했다. |

실패한 세 기능을 각각 한 번 더 시험했다. 총 7회 중 성공한 네 건 모두 한글 응답이었고 기본 문구로 대체되지 않았다. 실제 응답은 기능별 한 건씩이므로 평소 속도나 신뢰도를 대표하지 않는다. 일반 안내·메모·재등록·코칭 함수는 각각 15·12·11·10판으로 JWT 인증이 켜져 있다. 가상 계정·회원·센터와 연관 자료를 정리하고 잔존 여부를 확인했다. 공용 한도에는 실제 사용량이 반영되어 점검 직후 13회가 남았다.

## 재현 절차

2026-12-23 최종 점검에서 앱 테스트 619건, Chrome 화면 테스트 183건, 서버 단위 검사 22건, 격리 SQL 파일 30개를 통과했다. 앱과 Chrome에는 중복된 검사가 있다. 별도로 격리 웹 통합과 메일함 시나리오, Dart 정적 분석, 웹 릴리스 빌드 및 GitHub Pages의 실제 공개 주소를 확인했다.

저장소 루트에서 시작한다. 테스트용 Supabase는 `gyman-webcheck`라는 이름의 격리 사본에서만 사용한다. 메일 확인을 켠 별도 로컬 인증 서버는 28399번, Mailpit은 58324번을 쓴다. 웹 통합 시험은 별도로 58321번의 격리 Supabase를 사용한다. 기존 개발 DB에는 초기화나 시험용 SQL을 실행하지 않는다.

```powershell
$root = git rev-parse --show-toplevel
Set-Location -LiteralPath (Join-Path $root 'src/app')
flutter pub get --enforce-lockfile
dart analyze lib test tool
flutter test --no-pub
flutter test --no-pub --platform chrome test/web_p0.dart
flutter test --no-pub test/mailbox_check.dart
./tool/build_web_beta.ps1
```

Windows에서 Chrome 테스트가 로딩 중 멈추고 CanvasKit 경로에 404가 발생하면 격리한 앱 사본의 `test/canvaskit`에 현재 Flutter SDK의 `bin/cache/flutter_web_sdk/canvaskit`을 복사한 뒤 재시도한다. 2026-12-23 점검에서 이 방법으로 통과했다. 해당 파일은 배포와 커밋 대상에서 제외한다.

격리 웹 검사는 [전용 실행 파일](../src/app/tool/web_supabase_check.ps1)에 격리 프로젝트 폴더를 `-LocalProject`로 전달한다. 서버를 시작하기 전에 `-PrepareFunctionsOnly`로 외부 AI 호출 대역을 준비한다. [2초 검증용 파일](../src/app/test/fixtures/blue_2s.mp4)은 FFmpeg의 단색 입력으로 직접 생성한 32×32 MP4 영상이다. 메일 검사는 인증 서버의 발신 주소와 확인·복구 링크를 루프백으로, 복귀 주소를 `http://127.0.0.1:58300/Gyman/`으로 설정하고 로컬 SMTP 수신함만 연결한 뒤 실행한다.

DB 검증은 [변경 순서](../src/supabase/migrations/README.md)를 따르고, [탈퇴 사진](../src/supabase/tests/departing_chat_images.sql)과 [정산 보존](../src/supabase/tests/retention_financial_totals.sql)을 포함해 가상 자료를 되돌리는 SQL을 격리 환경에서 실행했다. 개발 서버에는 0074와 0075만 한 트랜잭션으로 예행한 후 실제 반영했다. 일반 로그인 계정에서 정리 함수를 실행할 권한이 없으며 배포 후 정리 대기는 0건이었다.
