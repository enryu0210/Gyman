-- 회원 공개용 코멘트와 코치의 판정 이력을 분리하고 수정은 새 행으로 남긴다.
BEGIN;
SET LOCAL lock_timeout='5s';
CREATE TABLE public.exercise_reviews (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  video_id uuid NOT NULL REFERENCES public.class_videos(id) ON DELETE CASCADE,
  trainer_id uuid NOT NULL DEFAULT auth.uid() REFERENCES public.trainer_profiles(user_id) ON DELETE CASCADE,
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  exercise text NOT NULL CHECK (exercise IN ('front','side','deadlift','lunge','bench')),
  t_ms integer NOT NULL CHECK (t_ms BETWEEN 0 AND 120500),
  measured numeric CHECK (measured BETWEEN -500 AND 500),
  corrected numeric CHECK (corrected BETWEEN -500 AND 500),
  lower_bound numeric NOT NULL,
  upper_bound numeric NOT NULL,
  verdict text NOT NULL CHECK (verdict IN ('inside','outside','unknown')),
  CHECK (lower_bound BETWEEN -500 AND 500 AND upper_bound BETWEEN lower_bound AND 500),
  CHECK (exercise IN ('front','side') OR (lower_bound>=0 AND upper_bound<=180
    AND (corrected IS NULL OR corrected BETWEEN 0 AND 180)
    AND (measured IS NULL OR measured BETWEEN 0 AND 180)))
);
CREATE INDEX exercise_review_lookup ON public.exercise_reviews(trainer_id,exercise,video_id,created_at DESC);
ALTER TABLE public.exercise_reviews ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.exercise_reviews FROM PUBLIC,anon,authenticated;
GRANT SELECT ON public.exercise_reviews TO authenticated;
GRANT INSERT(video_id,exercise,t_ms,measured,corrected,lower_bound,upper_bound,verdict)
  ON public.exercise_reviews TO authenticated;

-- 원본의 행 권한과 현재 담당 여부, 건강정보 동의를 매 요청에서 다시 확인한다.
CREATE POLICY exercise_coach ON public.exercise_reviews FOR ALL TO authenticated
  USING (trainer_id=auth.uid() AND public.current_user_role()='trainer' AND EXISTS (
    SELECT 1 FROM public.class_videos v WHERE v.id=video_id
      AND public.is_member_of_trainer(v.member_id) AND public.can_record_member_health(v.member_id)
  ));

-- 클라이언트가 보낸 회원 ID를 신뢰하지 않고 접근 가능한 영상에서 회원을 결정한다.
CREATE FUNCTION public.exercise_history(p_video uuid,p_exercise text)
RETURNS TABLE(video_id uuid, filmed timestamptz, reviewed timestamptz, t_ms int,
  measured numeric, corrected numeric, lower_bound numeric, upper_bound numeric, verdict text)
LANGUAGE sql VOLATILE SECURITY INVOKER SET search_path='' AS $$
 SELECT r.video_id,v.created_at,r.created_at,r.t_ms,r.measured,r.corrected,r.lower_bound,r.upper_bound,r.verdict
 FROM public.class_videos src
 JOIN public.class_videos v ON v.member_id=src.member_id
 JOIN public.exercise_reviews r ON r.video_id=v.id
 WHERE src.id=p_video AND r.exercise=p_exercise
 ORDER BY r.created_at DESC,r.id DESC LIMIT 200
$$;
REVOKE ALL ON FUNCTION public.exercise_history(uuid,text) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.exercise_history(uuid,text) TO authenticated;
COMMIT;
