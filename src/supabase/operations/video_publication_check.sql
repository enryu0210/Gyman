-- 0081 적용 뒤 격리 DB에서만 실행한다. 가상의 네 계정과 모든 사진은 마지막에 롤백한다.
BEGIN;
DO $$
DECLARE
  coach uuid:=gen_random_uuid();
  outsider uuid:=gen_random_uuid();
  customer uuid:=gen_random_uuid();
  stranger uuid:=gen_random_uuid();
  actor uuid;
  profile uuid:=gen_random_uuid();
  video uuid:=gen_random_uuid();
  item uuid:=gen_random_uuid();
  picture text:=encode(decode('ffd8ff'||repeat('00',70)||'ffd9','hex'),'base64');
BEGIN
  FOREACH actor IN ARRAY ARRAY[coach,outsider,customer,stranger] LOOP
    INSERT INTO auth.users(id,email_confirmed_at,is_anonymous) VALUES(actor,now(),false);
    INSERT INTO auth.sessions(id,user_id,aal,created_at,updated_at) VALUES(actor,actor,'aal1',now(),now());
  END LOOP;
  INSERT INTO public.trainer_profiles(user_id,name) VALUES(coach,'담당'),(outsider,'다른 트레이너');
  INSERT INTO public.member_profiles(id,user_id,name,created_by_trainer_id)
      VALUES(profile,customer,'가상 수강생',coach),(gen_random_uuid(),stranger,'다른 수강생',outsider);
  INSERT INTO public.user_consents(user_id,terms_version,privacy_version,sensitive_version)
      VALUES(customer,'시험','시험','2026-08-10');
  INSERT INTO public.pt_contracts(member_id,trainer_id,total_sessions,start_date) VALUES(profile,coach,5,current_date);
  INSERT INTO public.class_videos(id,member_id,storage_path,uploaded_by)
      VALUES(video,profile,profile::text||'/sample.mp4',coach);
  INSERT INTO storage.objects(bucket_id,name) VALUES('class-videos',profile::text||'/sample.mp4');
  IF has_function_privilege('anon','public.my_video_scenes(integer)','execute')
     OR has_column_privilege('authenticated','public.class_video_publications','frame','select')
     OR has_table_privilege('authenticated','public.class_video_publications','insert,update,delete')
    THEN RAISE EXCEPTION '공개 자료 직접 권한 오류'; END IF;
  SET LOCAL ROLE authenticated;
  PERFORM set_config('request.jwt.claims',json_build_object('sub',coach,'session_id',coach)::text,true);
  INSERT INTO public.class_video_marks(id,video_id,created_by,t_ms,comment)
    VALUES(item,video,coach,1250,'고른 장면'),(gen_random_uuid(),video,coach,2700,'미승인');
  BEGIN
    PERFORM public.approve_video_scene(item,video,1250,'다른 문구',null,picture);
    RAISE EXCEPTION '오래된 초안 승인';
  EXCEPTION WHEN SQLSTATE 'PT409' THEN NULL; END;

  FOREACH actor IN ARRAY ARRAY[customer,stranger,outsider] LOOP
    PERFORM set_config('request.jwt.claims',json_build_object('sub',actor,'session_id',actor)::text,true);
    IF EXISTS(SELECT FROM public.class_videos WHERE id=video)
       OR EXISTS(SELECT FROM public.class_video_marks WHERE video_id=video)
       OR EXISTS(SELECT FROM storage.objects WHERE bucket_id='class-videos' AND name=profile::text||'/sample.mp4')
      THEN RAISE EXCEPTION '원본이나 초안 노출'; END IF;
    BEGIN
      PERFORM public.approve_video_scene(item,video,1250,'고른 장면',null,picture);
      RAISE EXCEPTION '다른 사람의 승인 허용';
    EXCEPTION WHEN insufficient_privilege THEN NULL; END;
  END LOOP;
  FOR step IN 1..5 LOOP
    PERFORM set_config('request.jwt.claims',json_build_object('sub',coach,'session_id',coach)::text,true);
    PERFORM public.approve_video_scene(item,video,1250,'고른 장면',null,picture);
    IF NOT EXISTS(SELECT FROM public.class_video_publications WHERE mark_id=item) THEN
      RAISE EXCEPTION '담당자가 공개 상태 확인 불가'; END IF;
    PERFORM set_config('request.jwt.claims',json_build_object('sub',stranger,'session_id',stranger)::text,true);
    IF EXISTS(SELECT FROM public.my_video_scenes()) THEN RAISE EXCEPTION '다른 회원 장면 노출'; END IF;
    PERFORM set_config('request.jwt.claims',json_build_object('sub',customer,'session_id',customer)::text,true);
    IF (SELECT count(*) FROM public.my_video_scenes())<>1 OR NOT EXISTS(
      SELECT FROM public.my_video_scenes() WHERE mark_id=item AND comment='고른 장면' AND jpeg=picture)
      THEN RAISE EXCEPTION '승인한 한 장만 표시해야 함'; END IF;
    IF EXISTS(SELECT FROM public.class_video_publications WHERE mark_id=item) THEN
      RAISE EXCEPTION '회원에게 관리 테이블 노출'; END IF;
    IF step=1 THEN
      PERFORM public.set_my_sensitive_consent(false,'2026-08-10',0,customer);
      IF EXISTS(SELECT FROM public.my_video_scenes()) THEN RAISE EXCEPTION '철회 뒤 노출'; END IF;
      PERFORM public.set_my_sensitive_consent(true,'2026-08-10',1,customer);
    ELSE
      PERFORM set_config('request.jwt.claims',json_build_object('sub',coach,'session_id',coach)::text,true);
      IF step=2 THEN PERFORM public.withdraw_video_scene(item);
      ELSIF step=3 THEN
        UPDATE public.class_video_marks SET comment='바뀐 초안' WHERE id=item;
        UPDATE public.class_video_marks SET comment='고른 장면' WHERE id=item;
      ELSIF step=4 THEN
        RESET ROLE;
        UPDATE public.member_profiles SET assigned_trainer_id=outsider WHERE id=profile;
        UPDATE public.member_profiles SET assigned_trainer_id=coach WHERE id=profile;
        SET LOCAL ROLE authenticated;
      ELSE DELETE FROM public.class_videos WHERE id=video;
      END IF;
    END IF;
    PERFORM set_config('request.jwt.claims',json_build_object('sub',customer,'session_id',customer)::text,true);
    IF EXISTS(SELECT FROM public.my_video_scenes()) THEN RAISE EXCEPTION '회수 실패 %',step; END IF;
  END LOOP;
END;
$$;
ROLLBACK;
