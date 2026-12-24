-- 공유의 단위는 승인한 한 장과 해당 코멘트다. 원본 링크를 내려주면 재생 범위를 제한할 수 없다.
BEGIN;
SET LOCAL lock_timeout='5s';
DROP POLICY IF EXISTS class_videos_member_read ON public.class_videos;
DROP POLICY IF EXISTS video_marks_member_read ON public.class_video_marks;
DROP POLICY IF EXISTS class_videos_objects_member_read ON storage.objects;

-- 원본과 초안에는 기존 인계·동의·세션 검사를 유지한다. 영상/코멘트를 다른 회원에게 옮기지 못하게 한다.
REVOKE UPDATE ON public.class_videos, public.class_video_marks FROM authenticated, anon, PUBLIC;
GRANT UPDATE(comment,body_part) ON public.class_video_marks TO authenticated;
CREATE POLICY video_mark_author ON public.class_video_marks AS RESTRICTIVE
  FOR INSERT TO authenticated WITH CHECK (created_by=auth.uid() AND t_ms BETWEEN 0 AND 120000);

-- 원본 영상의 제목이나 저장 경로를 복사하지 않는다. 단일 정지 화면은 별도 영구 URL 없이
-- 코멘트와 한 트랜잭션으로 회수할 수 있도록 크기를 제한한 바이트로 보관한다.
CREATE TABLE public.class_video_publications (
  mark_id uuid PRIMARY KEY REFERENCES public.class_video_marks(id) ON DELETE CASCADE,
  approved_by uuid NOT NULL REFERENCES public.trainer_profiles(user_id) ON DELETE CASCADE,
  approved_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  frame bytea NOT NULL CHECK(octet_length(frame) BETWEEN 64 AND 163840
    AND substring(frame FROM 1 FOR 3)=decode('ffd8ff','hex')
    AND substring(frame FROM octet_length(frame)-1)=decode('ffd9','hex'))
);
ALTER TABLE public.class_video_publications ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.class_video_publications FROM PUBLIC, anon, authenticated;
GRANT SELECT(mark_id,approved_at) ON public.class_video_publications TO authenticated;
CREATE POLICY trainer_publications ON public.class_video_publications FOR SELECT TO authenticated
  USING (private.business_session() AND approved_by=auth.uid()
    AND EXISTS(SELECT FROM public.class_video_marks m WHERE m.id=mark_id));

-- 오래 열어 둔 화면에서 다른 버전의 코멘트나 다른 영상의 프레임을 승인하지 않는다.
CREATE FUNCTION public.approve_video_scene(p_mark uuid, p_video uuid, p_t_ms integer,
  p_comment text, p_body_part text, p_frame text)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE
  target uuid;
  item public.class_video_marks;
BEGIN
  IF NOT private.business_session() OR public.current_user_role() IS DISTINCT FROM 'trainer'
     OR NOT private.current_assignment_record('class_videos',p_video) THEN
    RAISE insufficient_privilege;
  END IF;
  SELECT v.member_id INTO target FROM public.class_videos v
    JOIN public.member_profiles m ON m.id=v.member_id
    WHERE v.id=p_video AND m.deleted_at IS NULL AND m.user_id IS NOT NULL
      AND coalesce(m.assigned_trainer_id,m.created_by_trainer_id,auth.uid())=auth.uid()
      AND public.is_member_of_trainer(m.id)
    FOR SHARE OF m, v;
  IF NOT FOUND OR NOT private.health_record_allowed(target,false)
     OR NOT private.current_assignment_record('class_videos',p_video) THEN
    RAISE insufficient_privilege;
  END IF;
  SELECT * INTO item FROM public.class_video_marks
    WHERE id=p_mark AND video_id=p_video FOR UPDATE;
  IF NOT FOUND OR item.t_ms IS DISTINCT FROM p_t_ms OR item.t_ms NOT BETWEEN 0 AND 120000
     OR item.comment IS DISTINCT FROM p_comment OR item.body_part IS DISTINCT FROM p_body_part
     OR length(item.comment)>1000 OR length(trim(item.comment))=0
     OR p_frame IS NULL OR length(p_frame)>218456 THEN
    RAISE SQLSTATE 'PT409' USING MESSAGE='장면과 피드백을 다시 확인해 주세요.';
  END IF;
  INSERT INTO public.class_video_publications(mark_id,approved_by,frame)
    VALUES(item.id,auth.uid(),decode(p_frame,'base64'));
END;
$$;

-- 동의를 철회했거나 분석이 중단되어도 공개 취소는 가능해야 한다.
CREATE FUNCTION public.withdraw_video_scene(p_mark uuid)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
BEGIN
  IF NOT private.business_session() OR public.current_user_role() IS DISTINCT FROM 'trainer'
    OR public.is_my_trainer_paused() THEN RAISE insufficient_privilege; END IF;
  DELETE FROM public.class_video_publications WHERE mark_id=p_mark AND approved_by=auth.uid();
END;
$$;

-- 회원은 본인 세션에서 최신 승인본만 읽는다. 조회할 회원 ID를 클라이언트에서 받지 않는다.
CREATE FUNCTION public.my_video_scenes(p_offset integer DEFAULT 0)
RETURNS TABLE(mark_id uuid,t_ms integer,comment text,body_part text,approved_at timestamptz,
              lesson_at timestamptz,jpeg text)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $$
DECLARE
  owner_id uuid := public.current_member_profile_id();
BEGIN
  IF NOT private.business_session() OR public.current_user_role() IS DISTINCT FROM 'member'
    OR owner_id IS NULL THEN RAISE insufficient_privilege; END IF;
  RETURN QUERY
    SELECT a.mark_id,k.t_ms,k.comment,k.body_part,a.approved_at,
      CASE WHEN c.member_id=owner_id THEN s.scheduled_at END, encode(a.frame,'base64')
    FROM public.class_video_publications a
    JOIN public.class_video_marks k ON k.id=a.mark_id
    JOIN public.class_videos v ON v.id=k.video_id
    JOIN public.member_profiles m ON m.id=v.member_id AND m.id=owner_id
    JOIN public.user_consents u ON u.user_id=m.user_id
    LEFT JOIN public.sessions s ON s.id=v.session_id
    LEFT JOIN public.pt_contracts c ON c.id=s.contract_id
    WHERE m.user_id=auth.uid() AND m.deleted_at IS NULL AND u.sensitive_agreed_at IS NOT NULL
      AND u.sensitive_version IS NOT NULL AND private.current_assignment_record('class_videos',v.id)
      AND coalesce(m.assigned_trainer_id,m.created_by_trainer_id,a.approved_by)=a.approved_by
    ORDER BY a.approved_at DESC,a.mark_id LIMIT 6 OFFSET greatest(p_offset,0);
END;
$$;

-- 이전 앱에서 내용이 바뀌거나 동의를 철회했다가 다시 동의해도 자동으로 재공개하지 않는다.
CREATE FUNCTION private.clear_video_publications() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
BEGIN
  IF TG_TABLE_NAME='class_video_marks' THEN
    DELETE FROM public.class_video_publications WHERE mark_id=OLD.id;
  ELSIF TG_TABLE_NAME='user_consents' THEN
    DELETE FROM public.class_video_publications a USING public.class_video_marks k,
        public.class_videos v, public.member_profiles m
      WHERE a.mark_id=k.id AND k.video_id=v.id AND v.member_id=m.id AND m.user_id=OLD.user_id;
  ELSE
    DELETE FROM public.class_video_publications a USING public.class_video_marks k, public.class_videos v
      WHERE a.mark_id=k.id AND k.video_id=v.id AND v.member_id=OLD.id;
  END IF;
  RETURN NULL;
END;
$$;
CREATE TRIGGER unpublish_on_edit AFTER UPDATE OF comment,body_part,video_id,t_ms ON public.class_video_marks
  FOR EACH ROW EXECUTE FUNCTION private.clear_video_publications();
CREATE TRIGGER unpublish_on_withdraw AFTER UPDATE OF sensitive_agreed_at,sensitive_version
  ON public.user_consents FOR EACH ROW
  WHEN (NEW.sensitive_agreed_at IS NULL OR NEW.sensitive_version IS NULL)
  EXECUTE FUNCTION private.clear_video_publications();
CREATE TRIGGER unpublish_on_consent_delete AFTER DELETE ON public.user_consents
  FOR EACH ROW EXECUTE FUNCTION private.clear_video_publications();
CREATE TRIGGER unpublish_on_transfer AFTER UPDATE OF assigned_trainer_id,user_id,deleted_at
  ON public.member_profiles FOR EACH ROW
  WHEN (OLD.assigned_trainer_id IS DISTINCT FROM NEW.assigned_trainer_id
    OR OLD.user_id IS DISTINCT FROM NEW.user_id OR NEW.deleted_at IS NOT NULL)
  EXECUTE FUNCTION private.clear_video_publications();

REVOKE ALL ON FUNCTION private.clear_video_publications() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.approve_video_scene(uuid,uuid,integer,text,text,text),
  public.withdraw_video_scene(uuid), public.my_video_scenes(integer) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.approve_video_scene(uuid,uuid,integer,text,text,text),
  public.withdraw_video_scene(uuid), public.my_video_scenes(integer) TO authenticated;
NOTIFY pgrst,'reload schema';
COMMIT;
