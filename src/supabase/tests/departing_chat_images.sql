-- 가상 경로로 참조 수, 권한, 대화 삭제 후 재시도와 타인 파일 보호를 확인한다.
BEGIN;
DO $$
DECLARE
  trainer uuid := gen_random_uuid();
  first_user uuid := gen_random_uuid();
  other_user uuid := gen_random_uuid();
  shared_path text := trainer::text || '/shared.jpeg';
  own_path text := trainer::text || '/single.png';
  leftover text := trainer::text || '/unused.webp';
  picked text[];
BEGIN
  IF has_function_privilege('authenticated','public.pending_departure_images(uuid)','execute')
    OR has_function_privilege('anon','public.pending_departure_images(uuid)','execute')
    OR has_table_privilege('authenticated','private.pending_chat_removals','select')
  THEN RAISE EXCEPTION '일반 사용자에게 첨부 정리 권한이 있습니다.'; END IF;
  INSERT INTO auth.users(id) VALUES(trainer),(first_user),(other_user);
  INSERT INTO public.trainer_profiles(user_id,name) VALUES(trainer,'가상');
  INSERT INTO storage.objects(bucket_id,name,owner_id)
    SELECT 'chat-images',p,trainer::text FROM unnest(ARRAY[shared_path,own_path,leftover]) p;
  INSERT INTO public.messages(sender_id,receiver_id,image_path)
    VALUES(trainer,first_user,shared_path),(trainer,other_user,shared_path),(trainer,first_user,own_path);
  BEGIN
    INSERT INTO public.messages(sender_id,receiver_id,image_path) VALUES(first_user,trainer,leftover);
    RAISE EXCEPTION '다른 사람이 첨부한 파일로 메시지를 만들었습니다.';
  EXCEPTION WHEN check_violation THEN NULL; END;
  PERFORM public.prepare_member_deletion(first_user,NULL,NULL);
  PERFORM public.prepare_member_deletion(first_user,NULL,NULL);
  SELECT array_agg(path) INTO picked FROM public.pending_departure_images(first_user);
  IF picked IS DISTINCT FROM ARRAY[own_path]
    OR EXISTS(SELECT FROM public.pending_departure_images(other_user))
  THEN RAISE EXCEPTION '공유 중인 사진이나 미전송 사진이 섞였습니다.'; END IF;
  BEGIN
    INSERT INTO public.messages(sender_id,receiver_id,image_path) VALUES(trainer,other_user,own_path);
    RAISE EXCEPTION '삭제 중인 파일을 다른 대화에 첨부했습니다.';
  EXCEPTION WHEN check_violation THEN NULL; END;
  PERFORM public.prepare_member_deletion(other_user,NULL,NULL);
  IF (SELECT array_agg(path) FROM public.pending_departure_images(other_user))
       IS DISTINCT FROM ARRAY[shared_path]
  THEN RAISE EXCEPTION '마지막 연결 해제 후 파일이 누락됐습니다.'; END IF;
END $$;
ROLLBACK;
