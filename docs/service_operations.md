# Gyman 서비스 운영자와 센터 관리자

2026-12-19 · [권한과 운영 기능 SQL](../src/supabase/migrations/0052_service_operations.sql) · [센터 문의함 정책](support_inbox.md) · [검증 절차](e2e_verification_script.md)

Gyman 서비스 운영자와 센터 관리자는 별도 계정을 쓴다. 센터 관리자에게는 자기 센터의 PT 운영 권한을, 서비스 운영자에게는 서비스 전체의 지원·구독·장애 관리 권한을 준다. 로그인 후 각자 담당 업무 화면으로 이동한다.

| 업무 | 센터 관리자 | Gyman 서비스 운영자 |
| --- | --- | --- |
| 기본 화면 | 센터 대시보드. 트레이너 겸직 시 트레이너 홈의 관리자 바로가기 | Gyman 서비스 운영 |
| 회원·트레이너 현황, PT 계약·매출·수업 | 담당 센터 범위 | 접근 불가 |
| [트레이너 초대와 관리](center_trainers.md) | 담당 센터에서 초대·정보 수정·활동 중지 및 재개 | 접근 불가 |
| [미수금 회수와 회원 연락](receivable_followups.md) | 담당 센터의 연락 이력·납부 약속과 회수율 확인 | 접근 불가 |
| [회원 결제와 미수금](member_payments.md) | 담당 센터의 결제·환불 기록, 예정일과 연체 관리 | 접근 불가 |
| [운영비와 월별 손익](operating_profit.md) | 소속 센터의 기본급·경비 관리, 손익 조회와 엑셀 저장 | 접근 불가 |
| [월별 경영 리포트](monthly_report.md) | 소속 센터의 매출·회원·정산 비용 조회 및 엑셀 저장 | 접근 불가 |
| [정산 이의 제기함](settlement_appeals.md) | 소속 센터 트레이너의 이의 확인·답변 | 접근 불가 |
| [매출·수업 정산](trainer_settlements.md) | 소속 센터의 기준 설정·실적 정정·확정과 취소 | 접근 불가 |
| [회원 인수인계](member_handover.md) | 같은 센터의 담당 변경·예약 충돌 확인·변경 이력 조회 | 접근 불가 |
| PT 규정과 센터 FAQ 수정 | 담당 센터 범위 | 접근 불가 |
| 문의 열람·처리 | 접수 당시 담당 센터 | 전체 센터 및 센터 미배정 |
| 센터 등록·목록·구독·수납 기록 | 접근 불가 | 전체 활성 센터 |
| 장애 등록과 해결 처리 | 접근 불가 | 진행 중 전체와 최근 해결 20건 표시 |
| 회원 탈퇴 사유 | 접근 불가 | 앱에 최근 50건 표시. 사유·상세·시각만 요청 |
| [센터 관리자 초대](center_admin_invitations.md) | 접근 불가 | 발급·취소·재발급과 내역 확인 |
| 서비스 운영자 지정·권한 변경 | 앱에서 불가 | 앱에서 불가 |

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
- 새 센터를 등록한 뒤 초대 창에서 관리자 이름과 이메일을 입력한다. 기존 센터는 **센터 및 구독 → 관리자 초대**에서 진행한다. 수신자가 초대를 수락하면 센터 관리자 권한이 생긴다.
- 구독과 수납 상태는 확인 후 직접 기록한다. 기록이 없으면 미등록으로 표시한다. **실제 결제 승인·환불, 정기 청구나 자동 이용 제한은 실행하지 않는다.**
- 구독 변경은 이전 기록 번호를 대조해 다른 운영자의 최신 기록을 덮어쓰지 않도록 한다. 구독 이력에는 작성 계정과 시각, 장애에는 등록·해결 계정과 시각을 남긴다. 두 테이블 모두 비공개 스키마에 두고 행 수준 보안을 활성화했다. 앱에서 테이블을 직접 읽거나 쓰지 못한다. 장애는 담당자가 직접 등록하고 해결 처리한다.

## 운영자 지정과 회수

2026-12-19 개발 서버에 첫 서비스 운영자 전용 계정을 개설했다. 0052 적용 후 지정받은 주소로 Supabase Auth 초대를 보냈고, 초대 대상의 이메일 인증과 첫 로그인 기록을 확인한 뒤 새 계정에만 운영 권한을 부여했다. 기존 센터 관리자는 그대로 유지했다. 이메일·인증 계정 UUID·초대 링크는 저장소에 남기지 않는다.

### 첫 로그인

1. 초대 메일에서 이메일을 인증한다. 담당자는 초대 대상과 인증 계정이 일치하고 다른 업무 프로필이 없는지 확인해 운영 권한을 지정한다.
2. 권한 지정 전에 앱이 열려 회원 초대 코드 화면이 보이면 코드를 입력하지 않고 설정에서 로그아웃한다. 운영자 화면이 포함된 앱을 사용한다.
3. 비밀번호를 따로 설정하지 않았다면 앱 로그인 화면에서 **비밀번호를 잊으셨나요?** 를 선택해 전용 이메일로 재설정 메일을 요청한다. 앱의 인증 방식에 따라 요청한 기기에서 최신 메일 링크를 열고 새 비밀번호를 설정한다. [Supabase PKCE 동작 방식](https://supabase.com/docs/guides/auth/sessions/pkce-flow)
4. 다시 로그인한 뒤 **Gyman 서비스 운영** 화면을 확인한다. 회원 초대 코드 입력이나 센터 배정은 필요 없다.

### 서버 담당자용 절차

서버 담당자가 본인 확인을 마친 전용 인증 계정의 UUID를 확인한 뒤 아래 예시의 자리표시자를 바꿔 한 계정씩 실행한다. 일반 사용자 앱에는 이 권한을 제공하지 않는다. 기존 프로필을 승격하거나 덮어쓰지 않는다.

```sql
-- 신규 전용 계정에만 부여한다. 0행이면 계정과 프로필을 다시 확인한다.
INSERT INTO public.admin_profiles (user_id, center_id, name, is_service_operator)
SELECT u.id, NULL, 'Gyman 서비스 운영자', true
FROM auth.users u
WHERE u.id = '<승인한 전용 계정 UUID>'::uuid
  AND lower(u.email) = lower('<승인한 이메일>')
  AND u.email_confirmed_at IS NOT NULL AND u.last_sign_in_at IS NOT NULL
  AND u.deleted_at IS NULL AND (u.banned_until IS NULL OR u.banned_until <= now())
  AND NOT u.is_anonymous AND NOT u.is_sso_user AND coalesce(u.email_change, '') = ''
  AND EXISTS (SELECT 1 FROM auth.identities i WHERE i.user_id = u.id
              AND i.provider = 'email' AND lower(i.email) = lower(u.email))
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

1. 새 DB에서는 [마이그레이션 목록](../src/supabase/migrations/README.md)에 따라 0046 이후 0052, 0053을 순서대로 실행한다. 0047~0051은 다른 브랜치에서 쓰는 번호다. 이미 사용 중인 DB는 배정과 운영 권한을 겸한 기존 관리자가 없는지 먼저 확인한다.
2. 격리 PostgreSQL(PGlite)에서 현재 브랜치 47개 SQL과 다른 브랜치의 0051까지 포함한 52개 SQL 두 구성을 검증했다. 0052 재실행과 [센터 권한](../src/supabase/tests/center_access.sql), [문의함](../src/supabase/tests/support_inbox.sql), [운영 권한](../src/supabase/tests/service_operations.sql) 검사를 통과했다. 운영 권한 테스트는 가상 계정을 쓰고 트랜잭션을 되돌린다.
3. 2026-12-19 개발 DB에서 운영자 1명, 센터 관리자 1명, 겸직 충돌 0건을 확인했다. 해당 운영자의 인증 식별자로 읽기 전용 트랜잭션에서 행 보안 정책과 `operator_overview()`를 확인했다. 운영 현황에는 센터 2곳, 미배정 문의함에는 1건이 표시됐다. 이 중 미처리 건은 0건이다. 회원·트레이너·PT 계약·매출·메모의 직접 조회 결과는 각각 0건이었다. 실제 문의나 수납 상태는 바꾸지 않았다.
4. `src/app`에서 `flutter analyze`, `flutter test` 496개, `flutter test test/features/gallery/export.dart` 29개, `flutter build apk --debug`를 검증했다. 운영자 지정 후 [앱 권한 테스트](../src/app/test/features/service_operator_test.dart)와 로그인 분기, 문의함 검사를 다시 실행했다. 실제 기기에서 운영자 홈 진입 여부는 별도로 확인한다.
