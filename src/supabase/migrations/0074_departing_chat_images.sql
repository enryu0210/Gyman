-- 탈퇴 트랜잭션에서 삭제된 대화만 대상으로 한다. 외부 저장소에서 실패하면 재시도한다.
BEGIN;
SET LOCAL lock_timeout='5s';

CREATE TABLE IF NOT EXISTS private.pending_chat_removals (
  object_path text PRIMARY KEY,
  departing_user uuid NOT NULL,
  queued_at timestamptz NOT NULL DEFAULT now()
);
ALTER TABLE private.pending_chat_removals ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON private.pending_chat_removals FROM PUBLIC,anon,authenticated;
CREATE INDEX IF NOT EXISTS pending_chat_owner ON private.pending_chat_removals(departing_user);

-- 같은 경로가 다른 대화에 쓰이는 중이거나 삭제를 기다리는 중이면 원본을 보호한다.
CREATE OR REPLACE FUNCTION private.guard_chat_attachment() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
BEGIN
  IF NEW.image_path IS NULL THEN RETURN NEW; END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended(NEW.image_path,74));
  IF split_part(NEW.image_path,'/',1)<>NEW.sender_id::text
    OR NEW.image_path !~ '^[a-f0-9-]+/[a-zA-Z0-9_-]+[.](jpeg|jpg|png|webp)$'
    OR EXISTS (SELECT 1 FROM private.pending_chat_removals WHERE object_path=NEW.image_path)
    OR NOT EXISTS (SELECT 1 FROM storage.objects WHERE bucket_id='chat-images'
        AND name=NEW.image_path AND owner_id=NEW.sender_id::text)
  THEN RAISE EXCEPTION '첨부한 사진을 다시 선택해 주세요.' USING ERRCODE='23514'; END IF;
  RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION private.guard_chat_attachment() FROM PUBLIC,anon,authenticated;
DROP TRIGGER IF EXISTS guard_chat_attachment ON public.messages;
CREATE TRIGGER guard_chat_attachment BEFORE INSERT ON public.messages
  FOR EACH ROW EXECUTE FUNCTION private.guard_chat_attachment();

CREATE OR REPLACE FUNCTION private.queue_chat_attachment() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
BEGIN
  -- 회원 폴더는 기존 절차에서 비운다. 트레이너 폴더 전체를 삭제해서는 안 된다.
  IF OLD.image_path IS NULL OR split_part(OLD.image_path,'/',1)<>OLD.sender_id::text
    OR OLD.image_path !~ '^[a-f0-9-]+/[a-zA-Z0-9_-]+[.](jpeg|jpg|png|webp)$'
    OR NOT EXISTS (SELECT 1 FROM public.trainer_profiles WHERE user_id=OLD.sender_id)
    THEN RETURN OLD; END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended(OLD.image_path,74));
  IF NOT EXISTS (SELECT 1 FROM public.messages WHERE image_path=OLD.image_path)
    AND EXISTS (SELECT 1 FROM storage.objects WHERE bucket_id='chat-images'
      AND name=OLD.image_path AND owner_id=OLD.sender_id::text)
  THEN
    INSERT INTO private.pending_chat_removals(object_path,departing_user)
      VALUES (OLD.image_path,OLD.receiver_id) ON CONFLICT DO NOTHING;
  END IF;
  RETURN OLD;
END;
$$;
REVOKE ALL ON FUNCTION private.queue_chat_attachment() FROM PUBLIC,anon,authenticated;
DROP TRIGGER IF EXISTS queue_chat_attachment ON public.messages;
CREATE TRIGGER queue_chat_attachment AFTER DELETE ON public.messages
  FOR EACH ROW EXECUTE FUNCTION private.queue_chat_attachment();

-- 저장소 API가 일부만 지워도 실제로 사라진 경로만 큐에서 뺀다.
CREATE OR REPLACE FUNCTION public.pending_departure_images(p_user uuid)
RETURNS TABLE(path text) LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
BEGIN
  DELETE FROM private.pending_chat_removals q WHERE q.departing_user=p_user
    AND NOT EXISTS (SELECT 1 FROM storage.objects o WHERE o.bucket_id='chat-images' AND o.name=q.object_path);
  IF EXISTS (
    SELECT 1 FROM private.pending_chat_removals q
    JOIN storage.objects o ON o.bucket_id='chat-images' AND o.name=q.object_path
    WHERE q.departing_user=p_user AND
      (o.owner_id IS DISTINCT FROM split_part(q.object_path,'/',1)
       OR EXISTS (SELECT 1 FROM public.messages m WHERE m.image_path=q.object_path))
  ) THEN RAISE EXCEPTION '사진 참조 재확인 필요'; END IF;
  RETURN QUERY SELECT q.object_path FROM private.pending_chat_removals q
    WHERE q.departing_user=p_user ORDER BY q.object_path LIMIT 100;
END;
$$;
REVOKE ALL ON FUNCTION public.pending_departure_images(uuid) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.pending_departure_images(uuid) TO service_role;
NOTIFY pgrst,'reload schema';
COMMIT;
