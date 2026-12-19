# Gyman 서비스 운영자와 센터 관리자

2026-12-19 · [권한과 운영 기능 SQL](../src/supabase/migrations/0052_service_operations.sql) · [센터 문의함 정책](support_inbox.md) · [검증 절차](e2e_verification_script.md)

Gyman 서비스 운영자와 센터 관리자는 별도 계정을 쓴다. 센터 관리자에게는 자기 센터의 PT 운영 권한을, 서비스 운영자에게는 서비스 전체의 지원·구독·장애 관리 권한을 준다. 로그인 후 각자 담당 업무 화면으로 이동한다.

| 업무 | 센터 관리자 | Gyman 서비스 운영자 |
| --- | --- | --- |
| 기본 화면 | 센터 대시보드. 트레이너 겸직 시 트레이너 홈의 관리자 바로가기 | Gyman 서비스 운영 |
| 회원·트레이너 현황, PT 계약·매출·수업 | 담당 센터 범위 | 접근 불가 |
| PT 규정과 센터 FAQ 수정 | 담당 센터 범위 | 접근 불가 |
| 문의 열람·처리 | 접수 당시 담당 센터 | 전체 센터 및 센터 미배정 |
| 센터 등록·목록·구독·수납 기록 | 접근 불가 | 전체 활성 센터 |
| 장애 등록과 해결 처리 | 접근 불가 | 진행 중 전체와 최근 해결 20건 표시 |
| 회원 탈퇴 사유 | 접근 불가 | 앱에 최근 50건 표시. 사유·상세·시각만 요청 |
| 운영자 지정·권한 변경 | 앱에서 불가 | 앱에서 불가 |

예를 들어 성수점 관리자는 자기 센터의 재등록 대상과 미처리 문의만 확인한다. 서비스 운영자는 성수점의 Gyman 구독 수납 상태를 기록하고 미배정 문의를 처리할 수 있다. 성수점의 개별 PT 계약, 회원 목록이나 트레이너 메모를 열람할 권한은 부여하지 않는다. 문의 본문과 탈퇴 상세에는 작성자가 직접 적은 개인 정보가 포함될 수 있으므로 지정 계정만 사용한다.

## 화면

Flutter 갤러리에서 예시 데이터로 실제 앱 화면을 렌더링했다. 아래 숫자와 지점명은 개발 DB의 조회 결과와 무관하다.

| 운영 홈 | 센터 및 구독 | 수납 기록 |
| --- | --- | --- |
| [<img src="screenshots/2026-12-19/operator/01-dashboard.png" width="200" alt="서비스 운영 홈">](screenshots/2026-12-19/operator/01-dashboard.png) | [<img src="screenshots/2026-12-19/operator/02-centers.png" width="200" alt="센터 목록과 연체 필터">](screenshots/2026-12-19/operator/02-centers.png) | [<img src="screenshots/2026-12-19/operator/03-subscription.png" width="200" alt="구독과 수납 기록">](screenshots/2026-12-19/operator/03-subscription.png) |

[장애 등록·해결](screenshots/2026-12-19/operator/04-incidents.png) · [전체 문의함](screenshots/2026-12-19/operator/05-inbox.png) · [미배정 필터](screenshots/2026-12-19/operator/06-unassigned.png) · [탈퇴 사유](screenshots/2026-12-19/operator/07-deletions.png)

## 권한 판정과 저장

- 기존 `user_role`의 관리자 프로필을 유지한다. [앱 권한 판정](../src/app/lib/features/auth/role_repository.dart)과 [라우터](../src/app/lib/core/router/auth_redirect.dart)는 관리 범위를 센터·서비스·없음으로 구분한다. 계정과 권한 조회 대상이 일치하는 동안만 관리 화면을 표시한다. 권한이 없는 주소를 직접 열면 자신의 홈으로 이동한다.
- 활성 관리자 중 센터가 배정되고 운영자 표시가 꺼진 계정은 `/admin/*`을 사용한다. 트레이너 겸직이 가능하다. 센터 배정도 운영 권한도 없는 관리자는 설정에서 문의하거나 로그아웃할 수 있다.
- `/operator/*`는 센터 배정이 없고 운영자로 지정된 활성 관리자 전용이다. DB 제약으로 운영자에게 센터를 함께 배정할 수 없다. 활성 트레이너나 회원 프로필이 생기면 서비스 운영 권한이 중단된다. 별도의 권한 회수가 필요하면 아래 절차를 사용한다.
- DB는 운영 함수 5개를 호출할 때마다 전용 계정인지 검사한다. [문의함](support_inbox.md)과 탈퇴 사유의 행 수준 보안 정책도 같은 운영자 판정을 사용한다. 앱은 탈퇴 계정 식별번호와 역할을 조회할 수 없다. 센터 관리자가 센터 테이블에서 수정할 수 있는 항목은 규정뿐이다.
- 새 센터를 등록할 때 관리자 계정을 자동 생성하지 않는다. 구독과 수납 상태는 확인 후 직접 기록한다. 기록이 없으면 미등록으로 표시한다. **실제 결제 승인·환불, 정기 청구나 자동 이용 제한은 실행하지 않는다.**
- 구독 변경은 이전 기록 번호를 대조해 다른 운영자의 최신 기록을 덮어쓰지 않도록 한다. 구독 이력에는 작성 계정과 시각, 장애에는 등록·해결 계정과 시각을 남긴다. 두 테이블 모두 비공개 스키마에 두고 행 수준 보안을 활성화했다. 앱에서 테이블을 직접 읽거나 쓰지 못한다. 장애는 담당자가 직접 등록하고 해결 처리한다.

## 운영자 지정과 회수

2026-12-19 개발 DB에 0052를 적용했다. 적용 전후 활성 센터 2곳, 센터 관리자 1명, 서비스 운영자 0명, 미배정 문의 1건을 확인했다. 계정 생성·승격·문의 재배정은 하지 않았다. **운영자 전용 계정이 지정되기 전에는 미배정 문의를 앱에서 처리할 수 없다.**

서버 담당자가 본인 확인을 마친 전용 인증 계정의 UUID를 확인한 뒤 아래 예시의 자리표시자를 바꿔 한 계정씩 실행한다. 일반 사용자 앱에는 이 권한을 제공하지 않는다. 기존 프로필을 승격하거나 덮어쓰지 않는다.

```sql
-- 신규 전용 계정에만 부여한다. 0행이면 계정과 프로필을 다시 확인한다.
INSERT INTO public.admin_profiles (user_id, center_id, name, is_service_operator)
SELECT u.id, NULL, 'Gyman 서비스 운영자', true
FROM auth.users u
WHERE u.id = '<승인한 전용 계정 UUID>'::uuid
  AND NOT EXISTS (SELECT 1 FROM public.trainer_profiles t WHERE t.user_id = u.id)
  AND NOT EXISTS (SELECT 1 FROM public.member_profiles m WHERE m.user_id = u.id)
ON CONFLICT (user_id) DO NOTHING
RETURNING user_id, is_service_operator;
```

권한을 회수할 때만 다음 SQL을 별도로 실행한다. 운영 기능은 다음 DB 요청부터 거부된다. 앱에서 다시 로그인해 권한과 기존 화면이 갱신됐는지 확인한다.

```sql
UPDATE public.admin_profiles
SET is_service_operator = false, deleted_at = now()
WHERE user_id = '<회수할 전용 계정 UUID>'::uuid
  AND center_id IS NULL AND is_service_operator AND deleted_at IS NULL
RETURNING user_id, is_service_operator, deleted_at;
```

## 적용과 검증

1. 새 DB에서는 [마이그레이션 목록](../src/supabase/migrations/README.md)에 따라 0046 이후 0052를 실행한다. 0047~0051은 다른 브랜치에서 쓰는 번호다. 이미 사용 중인 DB는 배정과 운영 권한을 겸한 기존 관리자가 없는지 먼저 확인한다.
2. 격리 PostgreSQL(PGlite)에서 현재 브랜치 47개 SQL과 다른 브랜치의 0051까지 포함한 52개 SQL 두 구성을 검증했다. 0052 재실행과 [센터 권한](../src/supabase/tests/center_access.sql), [문의함](../src/supabase/tests/support_inbox.sql), [운영 권한](../src/supabase/tests/service_operations.sql) 검사를 통과했다. 운영 권한 테스트는 가상 계정을 쓰고 트랜잭션을 되돌린다.
3. 개발 DB는 먼저 시험 적용 후 되돌리고, 실제 적용 후 함수 실행 권한과 컬럼 권한, 계정 및 문의 건수를 확인했다. 활성 운영자가 없어 실제 계정으로 운영 업무를 저장하지 않았다. 운영자 로그인과 쓰기 흐름은 [앱 테스트](../src/app/test/features/service_operator_test.dart)와 격리 DB에서 검증했다.
4. `src/app`에서 `flutter analyze`, `flutter test` 496개, `flutter test test/features/gallery/export.dart` 29개, `flutter build apk --debug`를 검증했다. 운영자 전용 계정을 지정한 뒤 실제 기기에서 양쪽 계정의 로그인·재로그인과 직접 주소 접근을 재확인한다.
