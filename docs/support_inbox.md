# 관리자 문의함의 센터별 권한

**2026-12-19 기준** · [0052 운영자 전용 계정과 관리 화면](service_operations.md) · [센터 권한 SQL](../src/supabase/migrations/0046_center_access.sql) · [수동 검증 절차](e2e_verification_script.md)

문의가 접수된 센터의 관리자만 해당 문의를 목록과 미처리 건수에서 확인하고 처리할 수 있다. 모든 센터를 담당하는 권한은 서비스 운영자로 명시적으로 지정된 계정에만 부여한다.

예를 들어 회원이 A센터에서 문의한 뒤 B센터로 옮기면 기존 문의는 A센터에 남는다. 이후 B센터에서 접수한 문의는 B센터 관리자가 맡는다. 관리자가 A센터에서 B센터로 옮기면 그 관리자가 과거 A센터에서 직접 작성했던 문의도 B센터 문의함에는 표시되지 않는다.

| 계정 | 조회 범위 | 처리 완료 가능 범위 |
| --- | --- | --- |
| 관리자 권한이 없는 회원·트레이너 등 | DB에서 본인이 작성한 문의만 조회 가능 | 없음 |
| 활성 센터 관리자 및 관리자 겸직 트레이너 | 관리자 프로필의 담당 센터 | 해당 센터의 미처리 문의 |
| 담당 센터가 없는 일반 관리자 | 없음 | 없음 |
| 센터 배정과 회원·트레이너 겸직이 없는 활성 서비스 운영자 | 센터 미배정 건을 포함한 전체 문의 | 전체 미처리 문의 |
| 비로그인 사용자 | 없음 | 없음 |

## 접수부터 처리까지

1. 앱은 로그인 계정과 문의 내용, 앱 버전을 전송한다. DB는 작성자와 로그인 계정의 일치를 확인하고 접수 당시의 역할과 센터, 접수 시각을 기록한다. 겸직자의 접수 센터는 트레이너 → 관리자 → 회원 순서로 정한다. 관리자 업무 범위는 관리자 프로필로만 결정한다.
2. 앱은 로그인 계정과 권한 조회 결과가 일치할 때만 문의함을 연다. 목록·미처리 건수·처리 요청에 같은 센터 조건을 사용한다. 계정이나 담당 센터의 변경을 확인하면 이전 결과를 폐기한다. DB의 행 수준 보안 정책(RLS)은 앱의 필터와 별개로 요청마다 권한을 검사한다.
3. 담당자는 미처리(`open`) 문의를 처리 완료(`handled`)로 한 번만 변경할 수 있다. 처리 시각은 DB가 기록한다. 본문·작성자·센터는 변경할 수 없다. 다른 담당자가 먼저 처리해 변경된 행이 없으면 앱은 성공으로 표시하지 않고 목록과 건수를 다시 조회한다.

| 문의 작성 안내 | 센터 관리자 문의함 |
| --- | --- |
| [<img src="screenshots/2026-12-19/inquiry.png" width="220" alt="문의 작성 안내">](screenshots/2026-12-19/inquiry.png) | [<img src="screenshots/2026-12-19/center-inbox.png" width="220" alt="센터 관리자 문의함">](screenshots/2026-12-19/center-inbox.png) |

두 화면은 Flutter 테스트에서 예시 데이터로 렌더링했다.

## 기존 문의와 운영 권한

접수 당시 센터를 확인할 수 없는 과거 문의나 센터 연결 전 접수한 문의는 `center_id`를 비워 둔다. 현재 소속으로 일괄 배정하면 과거 내용이 다른 센터에 공개될 수 있다. 서비스 운영자 권한은 기본적으로 꺼져 있으며 앱에서 스스로 부여할 수 없다.

2026-12-19 개발 DB에 [서비스 운영자 전용 계정](service_operations.md)을 지정한 뒤 활성 서비스 운영자 1명, 미배정 문의 1건을 확인했다. 미배정 건 중 미처리는 0건이다. 운영자는 전체 문의함의 **센터 미배정만 보기**로 확인할 수 있다. 기존 센터 관리자 권한과 문의 상태는 변경하지 않았다.

다른 환경에서는 아래 읽기 전용 SQL로 본문과 개인 정보를 조회하지 않고 상태를 다시 확인할 수 있다.

```sql
SELECT count(*) AS unassigned_inquiries
FROM public.support_inquiries WHERE center_id IS NULL;

SELECT count(*) AS active_operators
FROM public.admin_profiles WHERE deleted_at IS NULL AND is_service_operator;

SELECT policyname, cmd, qual, with_check
FROM pg_policies
WHERE schemaname = 'public' AND tablename = 'support_inquiries';
```

## 적용과 검증

- 새 DB에는 앱을 실행하기 전에 [마이그레이션 안내](../src/supabase/migrations/README.md)에 따라 0046까지 적용한 뒤 0052를 적용한다. 로그인 시 관리자 프로필의 `is_service_operator` 컬럼이 필요하다.
- 개발 DB에 적용된 버전과 이력을 맞추기 위해 `feature/web-beta-readiness`의 `a884a7a`에서 0046과 [기존 권한 테스트](../src/supabase/tests/center_access.sql)를 그대로 가져왔다. 이 SQL은 프로필 소속 변경, 다른 센터 계약, 메모와 탈퇴 사유에 대한 접근도 제한한다. 이미 적용된 환경에서 과거 SQL을 다시 실행하지 않는다.
- 개발 DB는 정책·컬럼 권한·트리거와 집계만 읽기 전용으로 확인했다. 쓰기 검증은 Supabase 인증 환경을 모사한 격리 PostgreSQL(PGlite)에서 진행했다. 0046까지 적용한 뒤 기존 권한 테스트와 [문의함 회귀 테스트](../src/supabase/tests/support_inbox.sql)를 실행했다. 두 센터의 조회·처리 분리, 작성자 위조, 관리자 이동·해제, 중복 처리를 확인했다.
- 앱에서 [문의함 테스트](../src/app/test/features/support_inbox_test.dart) 7개를 포함한 전체 테스트 488개, 갤러리 시나리오 28개, 정적 분석과 Android 디버그 빌드가 통과했다. 실기기에서 실제 센터 계정으로 문의를 작성하거나 처리하지 않았다.
