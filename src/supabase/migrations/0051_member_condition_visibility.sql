-- 회원과 트레이너가 같은 로그인 역할을 사용한다. 행 접근 정책만으로는 본인의
-- 특이사항에서 트레이너 전용 메모까지 읽을 수 있으므로 일반 조회 열을 명시한다.
BEGIN;
SET LOCAL lock_timeout = '5s';

REVOKE SELECT ON public.member_conditions FROM PUBLIC, anon, authenticated;
REVOKE SELECT (trainer_note) ON public.member_conditions FROM PUBLIC, anon, authenticated;
GRANT SELECT (id, member_id, code, label, source, member_note, active,
              recorded_by, created_at, updated_at, archived_on_handover)
  ON public.member_conditions TO authenticated;

-- 인계·계약 해제 뒤에는 전용 메모의 과거 행도 반환하지 않는다.
-- 기존 회원 조회와 같은 테이블을 쓰되 전용 메모는 담당 트레이너의 요청에만 추가한다.
CREATE OR REPLACE FUNCTION public.trainer_member_conditions(p_member_id uuid)
RETURNS TABLE (
  id uuid, member_id uuid, code text, label text, source text, member_note text,
  trainer_note text, active boolean, recorded_by uuid, created_at timestamptz, updated_at timestamptz
)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$
  SELECT c.id, c.member_id, c.code, c.label, c.source, c.member_note,
         c.trainer_note, c.active, c.recorded_by, c.created_at, c.updated_at
  FROM public.member_conditions c
  WHERE c.member_id=p_member_id AND NOT c.archived_on_handover
    AND public.current_user_role()='trainer'
    AND public.is_member_of_trainer(p_member_id)
    AND EXISTS (SELECT 1 FROM public.trainer_profiles t WHERE t.user_id=auth.uid() AND t.deleted_at IS NULL)
    AND EXISTS (SELECT 1 FROM public.member_profiles m WHERE m.id=p_member_id AND m.deleted_at IS NULL)
  ORDER BY c.active DESC, c.created_at DESC, c.id;
$$;

REVOKE ALL ON FUNCTION public.trainer_member_conditions(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.trainer_member_conditions(uuid) TO authenticated;
NOTIFY pgrst, 'reload schema';
COMMIT;
