# 센터 전용 웹 배포와 초대 전 점검

2026-12-24 기준 · [P0 검증 기록](center_p0_2026-12-24.md) · [가상 회원 리허설](center_rehearsal.md) · [현장 운영표 사용법](center_pilot.md) · [개인정보 문서 대조](legal_docs_gap_check.md)

**현재는 가상 자료만 사용한다.** 이 절차는 새 프로젝트에 적용할 구성이다. `gyman-dev`의 계정·서버와 기존 GitHub Pages는 변경하지 않았다. 새 서비스 가입·결제, 운영 인증 설정 변경, 자료 이전, 실회원 초대는 이번 실행 범위에서 제외했다.

**추가 보안 점검**  [역할·초대·로그인 세션 검증](security_review_2026-12-24.md)을 먼저 확인한다. 새 앱과 서버 0077·0078을 함께 반영한다. 기존 미사용 회원 코드는 새 수신 이메일로 재발급해야 한다. `private`, `gyman_guard`, `center_ops`는 외부 노출 스키마에서 제외한다.

## 1. 환경을 분리한다

| 빌드 대상 | 웹 경로 | 연결과 문서 |
|---|---|---|
| `Beta` 기본값 | `/Gyman/` | 기존 개발 베타, 처리방침 `2026-12-23.2` |
| `Rehearsal` | `/` | `http://127.0.0.1:58321`만 허용, 모의 AI와 격리 메일함 |
| `Center` | 전용 HTTPS 도메인의 `/` | 별도 Supabase 프로젝트, 실사용 전까지 가상 시험 표시 |

센터 두 빌드의 시험 약관 버전은 `2026-12-17`, 시험 처리방침은 `2026-12-24.center.2`이다. 기존 동의와 구분한다. 실제 계약에 맞춰 고지문과 버전을 확정하고 앱·SQL·점검 스크립트를 함께 갱신한 뒤 재검증한다. `rg '2026-12-24.center.2|center-1|GYMAN_CENTER_WEB' src ops`로 참조를 확인한다.

### 빈 서버 초기화

1. 운영 담당자가 신규 프로젝트의 소유자, 지역, 비용 한도와 접근 권한을 확인한다. 원격의 프로젝트 식별자와 DB 연결 대상을 대조한다. 개발 서버의 계정·파일·키를 복사하지 않는다.
2. [설치 SQL 생성기](../ops/center/prepare_database.ps1)는 데이터베이스에 직접 연결하지 않는다. `0001`부터 `0078`까지 개발 초기 자료 `0012_seed_dev.sql`을 제외하고 `pg_cron`과 필요한 권한을 준비한다. 마지막에 [전용 정책](../src/supabase/operations/center_access.sql)을 적용한다. `-BaseOnly`는 기본 스키마 시험용이다. 초기 설정 시 표·회원 또는 기존 업무 스키마가 있으면 중단한다. 중간에 실패하면 외부 유입을 막고 설치 내역을 검토한다. 부분 설치에 전체 SQL을 재실행하지 않는다.
3. 아래 명령은 검토할 SQL만 생성한다. 실제 적용은 승인된 전용 서버에만 한다. 대상과 SSL 검증 설정을 확인한 별도 `psql` 연결에서 `-X -v ON_ERROR_STOP=1 -f`로 실행하고 설치 파일 목록과 커밋을 남긴다. Supabase CLI의 이력은 자동으로 채워지지 않으므로 이후 마이그레이션을 일괄 재적용하지 않는다.

```powershell
Set-Location -LiteralPath (git rev-parse --show-toplevel)
$file = Join-Path ([IO.Path]::GetTempPath()) ('center-' + [guid]::NewGuid().ToString('N') + '.sql')
& ./ops/center/prepare_database.ps1 | Set-Content -LiteralPath $file -Encoding utf8NoBOM
& ./ops/center/check_config.ps1
```

4. `center_ops`를 외부 API의 노출 스키마에 추가하지 않는다. 기존 요청 전 검사가 있으면 교체하지 말고 통합 여부부터 확인한다. [격리 권한 검사](../src/supabase/operations/center_access_check.sql)는 가상 자료를 생성하고 취소하므로 격리 서버에서만 사용한다. 운영에서는 [읽기 전용 점검](../src/supabase/operations/center_review.sql)으로 정책 누락 0건, 요청 검사 활성, 이력 권한 분리, 변경 트리거 11개, 이력 보호와 문서 상태를 확인한다. 새 표를 만들 때마다 적용 범위를 재검토한다.
5. [배포 함수 원본](../src/supabase/functions)에서 `delete-account`와 `generate-`로 시작하는 네 함수를 같은 커밋으로 준비한다. 프로젝트 식별자를 명시하고 JWT 검증을 유지한다. 임시 리허설 폴더와 모의 AI 코드는 배포하지 않는다. API 비밀 키는 인증된 서버 환경에서만 관리한다. AI 제공 조건과 입력 범위, 한도가 확정되기 전 실제 자료를 외부 모델에 전송하지 않는다. 영상 허용 크기는 앱·버킷·프로젝트의 상한을 함께 점검한다.

## 2. 웹과 발신 서버를 준비한다

| 설정값 | 용도 |
|---|---|
| `GYMAN_DEV_URL`, `GYMAN_CENTER_URL` | 각각 다른 `https://<식별자>.supabase.co` 주소, 끝 슬래시 제외 |
| `GYMAN_CENTER_PUBLIC_KEY` | 새 프로젝트의 공개용 키. 기존 JWT 형식은 `anon` 역할과 프로젝트 식별자도 검사 |
| `GYMAN_CENTER_ORIGIN` | 실제 센터 웹의 HTTPS 루트 주소, 끝 슬래시 포함 |
| `GYMAN_SMTP_HOST`, `GYMAN_SMTP_PORT`, `GYMAN_SMTP_FROM` | 인증한 전용 발신 도메인과 서버, 포트 465 또는 587 |
| `GYMAN_SMTP_USER`, `GYMAN_SMTP_PASSWORD`, `SUPABASE_ACCESS_TOKEN` | 관리용 프로세스에서만 주입. 마지막 토큰은 원격 반영 시에만 필요 |

[인증 설정 도구](../ops/center/configure_auth.ps1)는 기본 실행에서 입력을 검사한다. [설정 시험](../ops/center/check_config.ps1)은 가상 응답으로 개발 프로젝트·잘못된 키 등 차단 조건과 반영 후 재조회를 검사한다. 실제 관리 API와 발신은 별도 검증 대상이다.

```powershell
& ./ops/center/configure_auth.ps1
& ./ops/center/configure_auth.ps1 -Apply -WhatIf
```

실제 반영이 승인되면 기존 설정의 복구 경로부터 확보한다. 전용 프로젝트 이름은 `gyman-center` 또는 `gyman-center-` 뒤에 영문 소문자·숫자를 조합한다. `-Apply`를 사용하면 [인증 설정 API](https://supabase.com/docs/reference/api/v1-update-auth-service-config)로 이메일 확인 필수, 웹 복귀 주소 1개와 전용 SMTP를 설정한 뒤 주요 값을 다시 읽는다. 기존에 다른 발신 서버나 복귀 주소를 쓰는 경우 중단한다. 오류가 나면 부분 반영 여부를 대조한다. [발신 서버 안내](https://supabase.com/docs/guides/auth/auth-smtp)와 [복귀 주소 안내](https://supabase.com/docs/guides/auth/redirect-urls)를 기준으로 허용된 시험 주소에서 가입·복구·재로그인을 확인한다. 별도로 카카오와 Google의 앱 설정을 전용 프로젝트의 인증 콜백에 맞추고 본인 동의 후 웹 복귀까지 확인한다.

웹은 관리 토큰과 발신 비밀번호를 넘기지 않는 별도 빌드 환경에서 준비한다.

```powershell
$line = & ./src/app/tool/build_web_beta.ps1 -Target Center | Select-Object -Last 1
if ($line -notlike '센터 웹 출력 *') { throw '센터 웹 빌드 확인 필요' }
$env:GYMAN_WEB_ROOT = $line -replace '^센터 웹 출력 ',''
docker compose -p gyman-center -f ops/center/compose.yaml up -d --wait
```

[웹 서버](../ops/center/nginx.conf)는 빌드 산출물만 읽기 전용으로 제공하고 `127.0.0.1:58300`에 바인딩한다. [격리 HTTPS 시험](../ops/center/check_tls.ps1)은 한 시간짜리 임시 인증서와 전용 포트를 사용한다. 외부 공개에는 별도 HTTPS 종단과 인증서가 필요하다. 처음에는 시험 담당자에게만 허용한다. 앞단 프록시에서도 인증 복귀 주소의 쿼리와 토큰을 기록하지 않도록 설정한다. 루트·지원·처리방침·운영표 정상 응답과 숨김 파일·설정 파일 접근 거절을 확인한다. 정식 배포에는 검증한 이미지 버전과 빌드 해시를 고정하고 이전 웹 빌드를 보관한다.

## 3. 담당자의 업무 접근을 점검한다

- 로그인한 Data API 요청에 `x-gyman-client: center-1`이 없으면 426, 서버가 확인한 문서 버전이 맞지 않으면 403을 반환한다. 본인 동의 상태 확인·최초 등록과 재동의 경로를 열어 둔다. 이전 동의로는 업무를 재개할 수 없다. 인증 복구와 탈퇴 경로를 따로 확인한다.
- 이 헤더는 통신 규격을 구분한다. 사용 권한은 로그인과 역할·소속·담당자별 행 접근 정책으로 판단한다. 기존 정책에 문서 확인을 추가한 대상은 업무 표 24개와 `storage.objects`다. 기존에 발급된 파일 링크나 열린 구독까지 이 헤더로 회수할 수는 없다. 별도 프로젝트의 키·도메인을 분리하고 링크 만료, 구독 재연결과 담당 해제 후 권한을 시험한다.
- [PostgREST의 GET은 읽기 전용으로 처리된다](https://docs.postgrest.org/en/stable/references/transactions.html). `gyman_access` 서버 로그는 담당자 요청과 차단 판단을 기록한다. `continue`는 다음 단계 진행을 뜻한다. 실제 반환 행과 완료 상태는 별도 대조가 필요하다. 인증 토큰·필터·메모 원문을 이 로그에 추가하지 않는다.
- `center_ops.staff_access`에는 전용 회원 목록·상세 함수에서 반환 대상으로 처리한 회원, 채팅 등 11개 표의 성공한 변경, 담당자 앱에서 요청한 채팅 사진·수업 영상의 링크, 월별·AI 보고서 내보내기 요청을 남긴다. 예를 들어 관리자가 엑셀 저장창에서 취소해도 요청은 1건이다. 파일 저장 성공이나 외부 반출을 증명하지 않는다. 전송 IP는 권한 판단에 쓰지 않으며 운영 프록시가 요청자의 임의 값을 제거하는지 확인한다.
- 센터 앱에서 발급하는 두 종류의 링크는 3분간 유효하다. 발급 뒤 기록이 실패하면 앱에서 링크를 표시하지 않는다. 이미 발급된 링크는 만료까지 열릴 수 있고 저장소 직접 요청에는 앱의 시간 제한이나 기록을 강제할 수 없다. 공용 경로에서 발급을 제한할지, 직접 요청을 별도 기록할지 운영 전에 결정한다.
- 운영 보안 담당자는 직접 조회, 채팅, 파일, 실시간 구독, 운영 도구와 관리 SQL 등 별도 경로에서 누가 누구의 어떤 자료를 처리했는지 표본 대조한다. 누락된 경로는 보완하거나 사용을 제한한다. 로그 사본은 운영 DB 관리자와 권한을 분리한 변경 방지 저장소로 전송하고, 수집 중단 알림과 복구 절차를 시험한다.
- [개인정보의 안전성 확보조치 기준 제8조](https://www.law.go.kr/LSW/admRulSideInfoP.do?admRulSeq=2100000281400&chrClsCd=010201&dashNo=&docCls=jo&joBrNo=00&joNo=0008&urlMode=admRulScJoRltInfoR)에 따라 적용 대상의 보관 기간과 점검 절차를 확인한다. 기본 1년 이상, 해당 조건에서는 2년 이상이므로 민감정보 처리 여부 등을 검토한다. 월별 점검은 내부 운영 제안이다. 점검 주기와 담당자, 다운로드 사유 확인, 이상 징후의 사후 조치를 승인해 기록한다. 기간 확정 전 자동 삭제를 설정하지 않았다.

## 4. 복원·파기와 개시 판단

[Supabase DB 백업에는 Storage 파일 본문이 포함되지 않는다](https://supabase.com/docs/guides/platform/backups). [격리 복원 시험](../ops/center/check_restore.ps1)에서는 임시 표와 비공개 영상으로 대조했다. [격리 전체 복원](../ops/center/check_full_restore.cjs)은 별도의 DB와 파일 사본에서 주요 표와 정책, 파일 내용, 탈퇴·파기·업무 이력을 검사한다. 운영 전에는 DB와 파일을 각각 암호화해 독립적으로 보관하고, 승인된 복원 환경에서 권한·원본 파일·탈퇴 및 파기 내역까지 대조한다. 복원 시 이미 파기한 자료가 되살아나지 않게 제외 내역을 적용한 뒤 재개한다.

[개인정보 보호법 제21조](https://www.law.go.kr/lsLinkCommonInfo.do?chrClsCd=010202&lsJoLnkSeq=1034553865)와 [제28조의8](https://www.law.go.kr/LSW/lsInfoP.do?ancYnChk=0&chrClsCd=010202&efYd=20260911&joNo=002808&lsiSeq=283839&urlMode=lsInfoP)을 기준으로 실제 계약, 보존 근거와 국외 처리 조건을 담당자가 검토한다. 웹·메일·인증·DB·파일·AI 제공사별 처리 항목, 국가, 시점과 방법, 수령자 및 연락처, 목적·보유 기간, 거부 방법과 영향을 확인한다. 운영사와 센터의 책임, 회원 탈퇴 후 남는 관리 기록·사진·영상의 보존 근거와 만료일, 로그 및 백업의 만료·파기 증빙도 확정한다. 기존 자료는 일괄 삭제하지 않는다.

| 실회원 초대 전 확인 | 담당 역할 | 완료 증빙 | 현재 |
|---|---|---|---|
| 분리 설치와 가상 운영 | 개발 | [리허설 결과](center_rehearsal.md) | 격리 통과 |
| 별도 프로젝트·도메인·발신 계약과 과금 한도 | 운영 | 소유자, HTTPS와 발신 도메인 검증, 복구 담당 | 미확정 |
| 접근 이력과 반출 관리 | 보안 | 실제 프록시 로그, 누락 보완, 보관소·점검 승인 | 앱 경로와 이력 사본 대조 통과 |
| 복구 목표·만료·파기 | 운영 | 전체 복구 시간과 허용 유실량, 파기 결과 | 격리 전체 복원 대조 통과 |
| 최종 약관과 제공사 고지 | 개인정보 담당 | 계약 대조본, 버전·동의·철회 검증 기록 | 시험본 |
| 실수신·본인 소셜 로그인·실기기 | 시험 담당 | 허가한 계정으로 복귀, 한글 입력·촬영·영상 재생 결과 | 보류 |
| 한 센터의 일정과 인원, 중단 연락망 | 센터 관리자 | 현장에서 시작일·인원·담당자 확정, 초대 승인 기록 | 미정 |

초대 승인 전까지 실제 정보를 입력하지 않는다. 타인 자료 노출, 인증 실패 반복, 기록 유실이나 감사 누락이 생기면 초대와 신규 입력을 중단한다. 웹과 API 접근을 함께 제한하고 기간·영향 범위와 비식별 증빙을 남긴다. 이전 웹과 서버 정책의 호환성을 확인하고 별도 환경에서 복구 검증 후 재개한다. 개발 서버로 자동 전환하거나 정책을 통째로 해제하지 않는다.
