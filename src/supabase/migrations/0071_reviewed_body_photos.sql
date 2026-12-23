-- 회원 본인은 검수된 분석에 실제로 연결된 사진만 받을 수 있다.
-- 담당자 변경과 휴직에 대한 기존 제한은 별도로 계속 적용한다.
BEGIN;
SET LOCAL lock_timeout='5s';
DROP POLICY IF EXISTS body_photos_select ON storage.objects;
CREATE POLICY body_photos_select ON storage.objects FOR SELECT TO authenticated USING (
  bucket_id='body-photos' AND (
    public.is_member_of_trainer(((storage.foldername(name))[1])::uuid)
    OR ((storage.foldername(name))[1]=public.current_member_profile_id()::text AND EXISTS (
      SELECT 1 FROM public.body_assessments a
      CROSS JOIN LATERAL jsonb_each_text(
        CASE WHEN jsonb_typeof(a.photos)='object' THEN a.photos ELSE '{}'::jsonb END
      ) photo
      WHERE a.member_id=public.current_member_profile_id() AND btrim(a.trainer_comment)<>''
        AND photo.value=objects.name
    ))
  )
);
COMMIT;
