# Supabase 마이그레이션

> Gyman 백엔드(PostgreSQL via Supabase)의 스키마 + RLS 정책을 코드로 관리합니다.
> **이 폴더의 SQL 파일이 스키마 정본이다.** 구현 현황·지켜야 할 제약은
> [`docs/shipped.md`](../../../docs/shipped.md).
> (⚠ `docs/data_model.md` 는 0020 까지만 반영된 낡은 초안 — 스키마 근거로 쓰지 말 것)

---

## 파일 구성

| # | 파일 | 역할 |
|---|------|------|
| 0001 | `0001_init_enums.sql` | ENUM 타입 정의 (역할/상태/가시성/AI 출처) |
| 0002 | `0002_init_centers.sql` | 헬스장 정보 |
| 0003 | `0003_init_profiles.sql` | 트레이너/회원 프로필 + AI 동의 컬럼 |
| 0004 | `0004_init_notes.sql` | 트레이너 전용 메모 + AI 출처 추적 |
| 0005 | `0005_init_contracts_sessions.sql` | PT 계약, 수업, 수업 기록 |
| 0006 | `0006_init_messages.sql` | 채팅 (Phase 2) |
| 0007 | `0007_init_outgoing_notifications.sql` | AI 안내 메시지 발송 큐 (AI-B) |
| 0008 | `0008_init_body_assessments.sql` | 체형 분석 (Phase 4) |
| 0009 | `0009_helper_functions.sql` | RLS 헬퍼 함수 |
| 0010 | `0010_rls_policies.sql` | 모든 RLS 정책 |
| 0011 | `0011_triggers_views.sql` | updated_at 트리거 + 계약 상태 view |
| 0012 | `0012_seed_dev.sql` | 개발용 시드 데이터 (수동 실행 가이드) |
| 0013 | `0013_member_profiles_offline_support.sql` | 회원 오프라인 등록(id PK, user_id nullable) |
| 0014 | `0014_member_created_by_trainer.sql` | created_by_trainer_id 로 RLS 한계 해결 |
| 0015 | `0015_trainer_favorite_exercises.sql` | 트레이너 즐겨찾기 종목 |
| 0016 | `0016_pre_session_notice_cron.sql` | Phase 1.8 수업 전날 안내 자동 적재(plpgsql + pg_cron) |
| 0017 | `0017_ai_call_logs.sql` | Phase 1.11 LLM 호출 감사 로그 + 일일 호출 한도 근거 |
| 0018 | `0018_view_security_invoker.sql` | v_contract_status RLS 일관성(security_invoker) |
| 0019 | `0019_member_invite_code.sql` | 회원 초대 코드 + 계정 연결 RPC(claim_member_profile) |
| 0020 | `0020_verify_invite_code.sql` | 초대 코드 검증 RPC(verify_invite_code, anon 실행 허용) |
| 0021 | `0021_session_status_requested.sql` | 회원 예약 신청용 session_status 'requested' 추가 (⑤) |
| 0022 | `0022_member_booking_request_rls.sql` | 회원 예약 신청 INSERT/철회 DELETE RLS (⑤) |
| 0023 | `0023_body_measurements.sql` | 인바디 수치(체중/체지방률/골격근량) — 변화 추이 그래프 S1 |
| 0024 | `0024_messages_rls_realtime.sql` | 채팅 RLS(`are_chat_peers` 계약 기반) + 실시간 publication (S2) |
| 0025 | `0025_trainer_dnd_and_msg_policy_cleanup.sql` | 트레이너 방해금지 시간 컬럼 + 메시지 정책 정리 |
| 0026 | `0026_chat_image_attachments.sql` | 채팅 사진 첨부 — 비공개 버킷 `chat-images` + Storage RLS |
| 0027 | `0027_class_videos.sql` | 수업 영상 보관 — 비공개 버킷 `class-videos` + RLS (2.7) |
| 0028 | `0028_self_workout_logs.sql` | 회원 셀프 운동 기록(컨디션 1~10) — 회원 rw / 트레이너 read (S4) |
| 0029 | `0029_admin_profiles.sql` | 관리자 인프라 — `admin_profiles` + 센터 범위 read RLS (3.1-A) |
| 0030 | `0030_admin_dashboard_views.sql` | 관리자 대시보드 집계 view(security_invoker) (3.1-B) |
| 0031 | `0031_center_settings.sql` | 센터 규정 + PT FAQ(`center_faqs`) + admin RLS 게이트 교체 (3.2-A) |
| 0032 | `0032_member_center_default.sql` | 버그 수정 — 회원 `center_id` NULL 로 FAQ·대시보드가 안 잡히던 문제 |
| 0033 | `0033_support_inquiries.sql` | 인앱 문의함 (3.5) |
| 0034 | `0034_account_deletion_and_consent.sql` | 익명화 탈퇴 로그 + 동의 이력(`user_consents`) (3.5) |
| 0035 | `0035_notice_read_tracking.sql` | 받은 안내 읽음 처리 — `read_at` + 좁은 SECURITY DEFINER RPC |
| 0036 | `0036_member_conditions.sql` | 회원 체형 특이사항(측만증·골반경사 등) + 출처 CHECK — 4.8 L1-a |
| 0037 | `0037_condition_coaching_rules.sql` | 제약 × 동작패턴 → 코칭 큐 규칙 + 기본 시드 19건 — 4.8 L1-b |
| 0038 | `0038_class_video_marks.sql` | 수업 영상 시점 지적(트레이너 마킹 → 회원 재생 시 표시) — 4.8 L2 |
| 0039 | `0039_body_assessment_foundation.sql` | 체형분석 기반 — 비공개 버킷 `body-photos` + Storage RLS + 사진 동의 컬럼 — 4.2 A |
| 0040 | `0040_member_ai_consent_optout.sql` | 회원 AI 사용 거부권 — `ai_consent_effective` 생성 컬럼 + 회원 전용 변경 트리거 (A-2) |
| 0041 | `0041_consent_coverage.sql` | 민감정보 동의 기록 + 미가입 회원 오프라인 동의 확인 게이트 (C·D-4) |
| 0042 | `0042_member_sensitive_consent.sql` | 담당 트레이너가 회원의 민감정보 동의 여부를 boolean 으로만 확인하는 SECURITY DEFINER 헬퍼 — AI 코칭 가이드(AI-1) |
| 0043 | `0043_booking_slots.sql` | 신청 시점부터 같은 시작 분에 트레이너·회원별로 예약 한 건만 허용한다. [사전 점검과 검증](../../../docs/booking_conflicts.md) |
| 0044 | `0044_booking_intervals.sql` | 0043의 시작 분 비교를 50분 구간으로 확장한다. 트레이너 또는 회원의 수업이 겹치면 차단하고 종료 시각부터 허용한다. `btree_gist` 확장을 사용한다. |
| 0045 | `0045_booking_availability.sql` | 트레이너별 요일 근무표와 본인 계약의 신청 가능 시간 조회를 추가한다. 신규 회원 신청은 근무 시간 내 50분 수업에 한해 10분 간격으로 허용한다. |
| 0046 | `0046_center_access.sql` | 문의와 관리자 집계를 센터별로 제한한다. 전체 문의와 탈퇴 사유 조회는 별도 운영 권한으로 구분한다. |
| 0047 | `0047_member_privacy.sql` | 담당 트레이너와 최초 동의 시각을 서버에서 기록한다. 탈퇴 시 대화·일지 삭제, 회원 익명화와 탈퇴 사유 기록을 함께 처리한다. |
| 0048 | `0048_booking_exceptions.sql` | 요일별 휴게 시간·날짜별 휴무를 신규 신청 후보 계산과 저장 검사에 적용한다. 기존 예약은 유지한다. |
| 0049 | `0049_member_handover.sql` | 센터 관리자에게 회원 인수인계와 이력 조회를 제공한다. 수업 기록과 예약을 유지하고 비공개 메모, 대화, 인계 전 자료와 파일을 분리한다. |
| 0050 | `0050_pre_session_notices.sql` | 전날 안내의 중복을 막고 인계로 취소한 미발송 건을 새 담당자 초안으로 준비한다. `generate-message-draft`도 함께 갱신한다. |
| 0051 | `0051_member_condition_visibility.sql` | 공개 설명은 회원이 읽을 수 있다. 체형 특이사항 전용 메모를 읽을 때는 담당자용 `trainer_member_conditions`를 사용한다. |
| 0052 | `0052_service_operations.sql` | [Gyman 전용 운영자](../../../docs/service_operations.md)를 센터 관리자와 분리하고 센터 등록, 구독·수납 이력, 장애 관리 기능을 제공한다. |
| 0053 | `0053_center_admin_invites.sql` | [센터 관리자 초대](../../../docs/center_admin_invitations.md)를 발급·취소·재발급한다. 수락할 때 지정 이메일과 업무 소속을 검증한다. |
| 0054 | `0054_center_trainer_invites.sql` | 센터 관리자가 트레이너 초대를 발급·취소·재발급한다. 수신자가 인증 후 수락하면 트레이너 프로필이 생긴다. |
| 0055 | `0055_center_trainers.sql` | [소속 트레이너 관리](../../../docs/center_trainers.md)를 위한 명단·정보 수정·활동 중지와 재개, 기존 세션의 업무 접근 및 예약 제한을 적용한다. |
| 0056 | `0056_handover_schedule.sql` | 인계할 수업을 새 담당자의 예약·근무·휴게·휴무와 대조한다. |
| 0057 | `0057_settlement_sources.sql` | 계약 등록과 수업 완료 시 실적을 보존하고 대시보드 누적 실적에 반영한다. |
| 0058 | `0058_center_settlements.sql` | [센터별 월 정산](../../../docs/trainer_settlements.md)의 기준 설정·정정·확정·취소와 권한 검사를 추가한다. |
| 0059 | `0059_settlement_appeals.sql` | [개인 정산과 이의 제기](../../../docs/settlement_appeals.md)를 위해 본인 확정 내역 조회와 이의 접수, 센터별 건수·목록·답변을 추가한다. |
| 0060 | `0060_center_monthly_report.sql` | [월별 경영 리포트](../../../docs/monthly_report.md)에서 사용할 센터별 매출 추이·계약 회원·정산 비용 조회 함수를 추가한다. |
| 0061 | `0061_operating_expenses.sql` | [운영비와 월별 손익](../../../docs/operating_profit.md)을 위한 센터별 운영비 관리와 통합 조회를 추가한다. |
| 0062 | `0062_member_payments.sql` | [회원별 결제·미수금·환불](../../../docs/member_payments.md)과 센터 월별 순수납 조회를 추가한다. |
| 0063 | `0063_receivable_followups.sql` | [미수금 회수와 회원 연락](../../../docs/receivable_followups.md) 이력 및 월별 회수율 집계를 추가한다. |
| 0064 | `0064_notice_ai_visibility.sql` | 회원에게 안내를 발송해도 AI 원문과 생성용 입력을 직접 조회할 수 없도록 한다. |
| 0065 | `0065_sensitive_consent.sql` | 초기 가입 기록을 보호하고 본인만 건강정보 동의를 철회하거나 다시 동의할 수 있게 한다. |
| 0066 | `0066_health_recording.sql` | 건강 기록·업로드·AI 초안 저장과 발송 시 동의를 확인한다. 수업 완료와 기록 변경을 한 번에 처리한다. |
| 0067 | `0067_ai_record_retention.sql` | 기존 AI 입력 사본을 지우고 신규 저장을 막는다. 초안 원본과 호출 이력을 30일 후 또는 탈퇴 시 파기한다. |
| 0068 | `0068_required_documents.sql` | 기존 필수 문서의 버전별 동의 이력을 보존하고 최신 두 문서의 재동의를 기록한다. |
| 0069 | `0069_booking_notice_refresh.sql` | 예약 확정·변경 시 전날 안내를 다시 확인한다. `generate-message-draft`를 함께 갱신한다. |
| 0070 | `0070_ai_retention_health.sql` | AI 파기 작업 지연과 만료·탈퇴 후 잔존을 집계해 서비스 운영자에게만 표시한다. |
| 0071 | `0071_reviewed_body_photos.sql` | 검수한 체형 분석에 연결된 사진만 회원이 저장소에서 받을 수 있게 제한한다. |
| 0072 | `0072_shared_ai_quota.sql` | 네 기능의 공용 한도, 중복 요청 선점과 만료 처리, 기본 메모 및 예약 재검증을 추가한다. [적용 순서](../../../docs/shared_ai_quota.md) |
| 0073 | `0073_center_ai_usage.sql` | [센터 AI 사용량](../../../docs/center_ai_usage.md)에 센터별 호출과 초안 대체 횟수를 집계한다. 공용 생성 함수 네 개를 함께 갱신한다. |
| 0074 | `0074_departing_chat_images.sql` | 탈퇴 시 트레이너 채팅 사진을 정리한다. 적용 후 `delete-account` 함수를 갱신한다. |
| 0075 | `0075_web_privacy_version.sql` | [웹 베타](../../../docs/web_beta_launch.md) 처리방침 2026-12-23.2의 재동의를 기록한다. |
| 0076 | `0076_fast_drafts.sql` | 빠른 작성 구분 |
| 0077 | `0077_access_boundaries.sql` | 세션과 업무 자료 접근 제한 |
| 0078 | `0078_member_invitation.sql` | 개인별 초대 확인 |
| 0079 | `0079_account_security.sql` | 관리자 인증 및 접속 관리 |
| 0080 | `0080_security_activity.sql` | 계정 활동 감지 |
| 0081 | `0081_class_video_publications.sql` | [수업 장면 승인](../../../docs/class_video_review.md) 후 회원 전용 사진 조회. 앱과 코칭 함수를 함께 갱신한다. |
| 0082 | `0082_body_photo_progress.sql` | [체형 사진 비교](../../../docs/body_photo_progress.md) 촬영 동의·검수·철회. 센터는 `operations/center_access.sql`도 함께 갱신한다. |
| 0083 | `0083_exercise_reviews.sql` | 운동 평가 저장 |
| 0084 | `0084_workout_sets.sql` | 회원별 세트 수치와 동의 검사 |
| 0085 | `0085_workout_access.sql` | [계정 연동 시험](../../../docs/workout_sets.md)에 필요한 일지 및 회원 목록 접근 권한 |

---

## 적용 현황

> **0068~0071**은 2026-12-23 개발 DB에 순서대로 반영했다. 기존 사용자 동의는 자동 갱신하지 않는다. 0069 직후 안내 함수를 바꿔야 예약 시각을 검증할 수 있다. 0070은 pg_cron을 사용한다. [통합 검증 및 운영 방법](../../../docs/web_beta_integration.md)

> ✅ **0001~0042 전부 Supabase SQL Editor 적용 완료**
> (0001~0034: 2026-07-06 / 0035~0039: 2026-07-25 / 0040·0041: 2026-08-10 / 0042: 2026-10-05).
>
> **0043·0044**는 2026-12-15에 Supabase CLI의 `db query --linked --file`로 개발 DB에 순서대로 적용했다. [기존 예약 대조 및 중복 차단 검증 결과](../../../docs/booking_conflicts.md#supabase-개발-db-적용-결과)
>
> **0045**는 2026-12-15에 같은 방식으로 개발 DB에 적용했다. **근무표를 저장하기 전까지 신규 회원 신청이 중지된다.** 트레이너는 새 앱에서 **설정 → 근무 시간**을 설정한다. [등록 방법과 검증 결과](../../../docs/booking_availability.md)
>
> **0046·0047**은 2026-12-17에 개발 DB에 함께 적용했다. `0047` 적용 후 `delete-account`를 배포한다. 기존 관리자의 운영 권한은 기본값인 꺼짐 상태다. [웹 검증 및 권한 운영](../../../docs/web_beta_readiness.md)
>
> **0048**은 2026-12-17에 개발 DB에 적용했다. 기존 수업 5건은 변경되지 않았다. [설정과 검증 결과](../../../docs/booking_exceptions.md)
>
> **0049**는 2026-12-17에 개발 DB에 적용했다. 기존 회원의 담당자는 변경하지 않았다. [인수인계 범위와 웹 검증](../../../docs/member_handover.md)
>
> **0050**은 2026-12-17에 개발 DB에 적용했다. 정기 작업이 없으면 `0016`의 스케줄 등록 블록만 사용한다. [전날 안내와 동시 실행 검증](../../../docs/pre_session_notices.md)
>
> **0051**은 2026-12-17에 개발 DB에 적용했다. `trainer_note` 직접 조회를 차단하므로 트레이너 앱도 함께 갱신한다. [화면과 검증 범위](../../../docs/member_condition_notes.md)
>
> **0052**는 2026-12-19 개발 DB에 적용했다. 기존 서비스 운영자 중 센터 배정이 있는 계정이 있으면 제약 검사에서 중단하므로 먼저 배정을 확인한다. 이 SQL은 운영자를 자동으로 지정하지 않는다.
>
> **0053**은 2026-12-19 개발 DB에 적용했다. 0052 이후에 실행한다. 기존 계정과 센터는 변경하지 않는다. 익명 사용자는 코드와 이메일이 일치하는 초대의 센터명만 확인할 수 있다.
>
> **0054·0055**는 2026-12-19 개발 DB에 적용했다. 0053 다음에 순서대로 실행한다. 0055는 기존 예약 조회와 회원 소속 판정에 활동 상태를 반영하고, 저장소와 업무 테이블에 제한 정책을 추가한다. 기존 계정의 소속과 상태를 일괄 변경하지 않는다. [검증 SQL](../tests/center_trainers.sql)은 격리 DB에서 실행한다.
>
> **0063**은 2026-12-21 개발 DB에 적용했다. 0062 다음에 실행한다. 기존 수납·예정일을 변경하지 않는다. [연락 및 회수율 검사](../tests/receivable_followups.sql)는 격리 DB에서 실행한다.
>
> **0062**는 2026-12-21 개발 DB에 적용했다. 0061 다음에 실행한다. 기존 계약에는 수납액과 미수금을 자동 입력하지 않는다. [수납 검증 SQL](../tests/member_payments.sql)은 격리 DB에서 실행한다.
>
> **0061**은 2026-12-21 개발 DB에 적용했다. 0060 다음에 실행한다. 기존 월 정산과 리포트는 유지하며 기존 달에 기본급이나 운영비를 자동 입력하지 않는다. [운영비 검증 SQL](../tests/operating_expenses.sql)은 격리 DB에서 실행한다.
>
> **0060**은 2026-12-19 개발 DB에 적용했다. 0059 이후 실행한다. 조회 전용이며 정산 및 회원 기록을 변경하지 않는다. [검증 SQL](../tests/center_monthly_report.sql)은 격리 DB에서 실행한다.
>
> **0059**는 2026-12-19 개발 DB에 적용했다. 0058 이후 실행한다. 기존 정산은 유지하고 일반 문의와 분리된 비공개 이의 내역을 생성한다. [검증 SQL](../tests/settlement_appeals.sql)은 가상 계정으로 격리 DB에서 실행한다.
>
> **0057·0058**은 2026-12-19 개발 DB에 적용했다. 0056 이후 두 파일을 번호 순으로 앱 업데이트 전에 실행한다. 기존 계약과 완료 수업을 정산에 연결하며 요율을 자동으로 설정하지 않는다. [정산 검증 SQL](../tests/trainer_settlements.sql)은 격리 DB에서 실행한다.
>
> **0056**은 2026-12-19 개발 DB에 적용했다. 0055 다음에 실행한다. [예약과 활동 중지 검증](../tests/handover_schedule.sql)은 격리 DB에서 실행한다.
>
> **0064**는 2026-12-23에 개발 DB에 적용했다. `0050`의 전날 안내 열을 사용한다. `0052~0063`이 없는 환경에서도 `0051` 다음에 적용할 수 있다. [검수와 발송 검증](../../../docs/ai_guidance_web_check.md)
>
> **0065·0066**은 2026-12-23 개발 DB에 순서대로 반영했다. DB를 먼저 적용하고 메모, 재등록, 코칭 함수와 앱을 갱신한다. [동의 변경과 보관 점검](../../../docs/sensitive_consent.md)
>
> **0067**은 `pg_cron`이 필요하다. 기존 입력 사본 및 30일 경과분도 즉시 파기하므로 [집계 SQL](../tests/ai_input_retention.sql)로 대상 건수를 먼저 확인한다. 2026-12-23 개발 DB 적용 후 AI 함수 네 개도 함께 갱신했다. [검증과 운영 점검](../../../docs/ai_record_retention.md)
>
> ⚠ **0041 적용 후에는 앱을 반드시 재빌드·재설치할 것.** `member_profiles` 에 BEFORE
> INSERT 트리거가 걸려 동의 확인 없는 회원 등록을 거부한다 → **구버전 앱은 [회원 추가]가
> 실패한다**(그 컬럼을 안 보내므로). 기기에 깔린 앱이 `0041` 이전 빌드라면 지금이 그 상태다.
> 다른 기능은 영향 없다 — 트리거가 INSERT 전용이라 기존 회원 수정·조회는 그대로 동작한다.
>
> **0043·0044**는 기존 중복을 자동으로 삭제하지 않는다. 충돌이 있으면 [사전 점검](../../../docs/booking_conflicts.md#적용-전-점검) 결과를 확인해 일정을 조율한 후 다시 실행한다.

---

## 적용 방법 (방법 A — 가장 쉬움, 권장)

**Supabase 대시보드에서 SQL Editor로 직접 실행.**

1. https://supabase.com/ 로그인 후 본인 프로젝트 진입
2. 좌측 메뉴 `SQL Editor` 클릭
3. **0001~0085**를 번호 순서대로 적용한다. 선택적인 개발 데이터 0012는 아래 5번을 따른다. 이미 적용한 파일은 반복 실행하지 않는다.
4. 각 파일 실행 후 `Success. No rows returned` 또는 에러 메시지 확인
5. 0012는 시드 데이터 → 개발 환경에서만 실행
6. 각 파일 하단의 **검증 SQL 주석**을 실행해 정책·CHECK 가 실제로 도는지 확인

### 적용 후 확인
- 좌측 메뉴 `Table Editor` → 위 표의 테이블들이 보이면 OK
- 좌측 메뉴 `Database` → `Policies` → 각 테이블에 RLS 정책 적용된 것 확인

---

## 적용 방법 (방법 B — Supabase CLI 사용)

CI/CD나 여러 환경 관리할 때 권장. 사전 설치 필요.

```bash
# 1. Supabase CLI 설치 (npm 사용)
npm install -g supabase

# 2. 프로젝트 루트에서 Supabase 초기화
cd F:/일/Gyman
supabase init

# 3. 원격 프로젝트와 연결 (Supabase 대시보드에서 프로젝트 ref 확인)
supabase link --project-ref <your-project-ref>

# 4. 마이그레이션 적용
supabase db push
```

> CLI는 `migrations/` 폴더의 SQL을 알파벳순으로 자동 적용 + `schema_migrations` 테이블에 기록 → 다음 실행 시 이미 적용된 파일은 건너뜀.

---

## 핵심 안전장치 요약

본 스키마는 단순히 테이블을 만드는 게 아니라, 다음 보안 원칙을 **DB 레벨에서 강제**합니다.

| 원칙 | 강제 수단 | 적용 파일 |
|------|----------|----------|
| 트레이너 전용 메모는 회원이 못 본다 | RLS `notes_member_deny` (이중 안전장치) | 0010 |
| AI 안내 메시지는 트레이너 검수 없이 발송 불가 | `CHECK (status <> 'sent' OR approved_at IS NOT NULL)` + RLS | 0007, 0010 |
| AI 체형 분석 결과는 트레이너 코멘트 후에만 회원 노출 | RLS `assess_member_read_after_review` | 0010 |
| 회원은 본인 계약/수업/메시지만 본다 | RLS 정책 다수 | 0010 |

---

## 마이그레이션 적용 후 필수 — RLS 통합 테스트

`docs/data_model.md` §7의 13개 시나리오(RLS-1 ~ RLS-12, AI-1)를 통과해야 합니다.
(그 문서는 아카이브지만 **§7 시나리오는 아직 유효**하다. 실기기 대본은 `docs/e2e_verification_script.md`.)

- Phase 0 종료 전: RLS-1 ~ RLS-8 통과 필수
- Phase 1 1.9/1.10 완료 시: RLS-9 ~ RLS-12, AI-1 추가 통과

테스트 코드는 추후 `src/app/test/integration/rls_test.dart` 또는 별도 Node.js 스크립트로 작성 예정.

---

## 신규 변경 시 워크플로

1. 새 파일은 다른 활성 브랜치까지 확인해 마지막 번호 다음부터 사용한다. 현재 다음 번호는 `0086`이다.
2. SQL 내용에 `-- 참고: docs/develop_plan.md §X` 같은 출처 주석 권장
3. Git 커밋
4. Supabase 대시보드/CLI로 적용
5. RLS 통합 테스트 영향 있는지 확인 후 시나리오 보강

> **절대 하지 말 것:** 이미 적용된 마이그레이션 파일을 수정하는 것.
> 새 파일을 추가해서 `ALTER TABLE ...` 형태로 변경하는 것이 원칙.
