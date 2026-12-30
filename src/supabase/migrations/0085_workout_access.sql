-- 새 로컬 DB는 기본 테이블 권한이 없을 수 있다. 행별 접근 범위는 기존 회원·계약 정책이 제한한다.
BEGIN;
SET LOCAL lock_timeout='5s';
ALTER TABLE public.self_workout_logs ENABLE ROW LEVEL SECURITY;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.self_workout_logs TO authenticated;
-- 호출자 권한으로 실행되는 회원 목록 뷰에서 실제로 사용하는 열만 읽는다.
ALTER TABLE public.member_profiles ENABLE ROW LEVEL SECURITY;
GRANT SELECT (user_id, center_id, name, phone, birth_date, goal, experience,
  injury_history, body_features, lifestyle, available_times, ai_consent, created_at,
  deleted_at, id, created_by_trainer_id, invite_code, body_photo_consent,
  ai_consent_member_optout, ai_consent_effective, offline_consent_confirmed_at,
  offline_consent_confirmed_by, assigned_trainer_id)
ON public.member_profiles TO authenticated;
COMMIT;
