-- 교체한 초안은 예전 검수 화면에서 보낼 수 없어야 한다. 직접 취소와 발송은 계속 중복 방지 대상이다.
BEGIN;
SET LOCAL lock_timeout='5s';
COMMENT ON COLUMN public.outgoing_notifications.replaced_on_handover IS
  '담당자 또는 예약 변경으로 시스템이 교체한 미발송 건. 직접 취소에는 적용하지 않음';

-- 오전 일괄 작업, 인계, 한 건의 예약 변경이 같은 시간 기준과 서식을 사용한다.
CREATE OR REPLACE FUNCTION private.enqueue_booking_notices(p_member uuid, p_handover boolean, p_session uuid)
RETURNS integer LANGUAGE plpgsql SET search_path = '' AS $$
DECLARE
  local_now timestamp := now() AT TIME ZONE 'Asia/Seoul';
  tomorrow date := local_now::date + 1;
  added integer;
BEGIN
  -- 인계와 동시에 시작된 경우 회원 잠금을 얻은 뒤 최신 계약을 다시 조회한다.
  IF p_session IS NULL THEN
    PERFORM 1 FROM public.member_profiles WHERE id=p_member AND deleted_at IS NULL FOR SHARE;
  ELSE
    -- 예약을 먼저 잠갔다면 인계 작업과 서로 기다리지 않는다.
    PERFORM 1 FROM public.member_profiles WHERE id=p_member AND deleted_at IS NULL FOR SHARE NOWAIT;
  END IF;
  IF NOT FOUND THEN RETURN 0; END IF;

  INSERT INTO public.outgoing_notifications (
    trainer_id,target_member_id,source_session_id,trigger_type,content,status,ai_generated,scheduled_for
  )
  SELECT c.trainer_id,c.member_id,s.id,'pre_session',
    m.name || '님, 안녕하세요! 내일 '
      || to_char(s.scheduled_at AT TIME ZONE 'UTC','MM월 DD일 HH24시 MI분')
      || ' 수업 예정입니다. 오늘 컨디션은 어떠신가요? 내일 뵙겠습니다!'
      || E'\n\n- ' || t.name || ' 트레이너 드림',
    'draft',false,(local_now::date + time '20:00') AT TIME ZONE 'Asia/Seoul'
  FROM public.sessions s JOIN public.pt_contracts c ON c.id=s.contract_id
    JOIN public.member_profiles m ON m.id=c.member_id
    JOIN public.trainer_profiles t ON t.user_id=c.trainer_id
  WHERE (p_session IS NULL OR s.id=p_session) AND c.member_id=p_member AND c.deleted_at IS NULL AND m.deleted_at IS NULL AND t.deleted_at IS NULL
    AND s.status='scheduled' AND (s.scheduled_at AT TIME ZONE 'UTC')::date=tomorrow
    AND (NOT p_handover OR local_now::time >= time '09:00' OR EXISTS (
      SELECT 1 FROM public.outgoing_notifications old
      WHERE old.source_session_id=s.id AND old.replaced_on_handover
    ))
    AND NOT EXISTS (
      SELECT 1 FROM public.outgoing_notifications n WHERE n.source_session_id=s.id
        AND n.trigger_type='pre_session' AND NOT n.replaced_on_handover
    )
  ORDER BY s.id FOR SHARE OF c,s,t
  -- 별도 탭·정기 작업·AI 요청이 동시에 검사해도 같은 수업은 한 건만 성공한다.
  ON CONFLICT (source_session_id) WHERE trigger_type='pre_session' AND NOT replaced_on_handover
  DO NOTHING;
  GET DIAGNOSTICS added = ROW_COUNT;
  RETURN added;
END;
$$;
REVOKE ALL ON FUNCTION private.enqueue_booking_notices(uuid,boolean,uuid) FROM PUBLIC,anon,authenticated;

CREATE OR REPLACE FUNCTION private.enqueue_member_notices(p_member uuid, p_handover boolean)
RETURNS integer LANGUAGE sql SET search_path='' AS $$
  SELECT private.enqueue_booking_notices(p_member,p_handover,NULL);
$$;

CREATE OR REPLACE FUNCTION private.refresh_booking_notice()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE
  member uuid;
BEGIN
  IF TG_OP='UPDATE' THEN
    IF (NEW.status,NEW.scheduled_at,NEW.contract_id) IS NOT DISTINCT FROM
       (OLD.status,OLD.scheduled_at,OLD.contract_id) THEN RETURN NEW; END IF;
    UPDATE public.outgoing_notifications
       SET status='canceled',replaced_on_handover=true
     WHERE source_session_id=NEW.id AND trigger_type='pre_session'
       AND status IN ('draft','approved') AND sent_at IS NULL;
  END IF;
  IF NEW.status='scheduled' AND (NEW.scheduled_at AT TIME ZONE 'UTC')::date=
     (now() AT TIME ZONE 'Asia/Seoul')::date+1 THEN
    SELECT member_id INTO member FROM public.pt_contracts WHERE id=NEW.contract_id;
    PERFORM private.enqueue_booking_notices(member,true,NEW.id);
  END IF;
  RETURN NEW;
EXCEPTION WHEN lock_not_available THEN
  RAISE SQLSTATE 'PT409' USING MESSAGE='담당자 변경 후 예약을 다시 확인해 주세요.';
END;
$$;
REVOKE ALL ON FUNCTION private.refresh_booking_notice() FROM PUBLIC,anon,authenticated;
DROP TRIGGER IF EXISTS refresh_booking_notice ON public.sessions;
CREATE TRIGGER refresh_booking_notice AFTER INSERT OR UPDATE OF status,scheduled_at,contract_id
  ON public.sessions FOR EACH ROW EXECUTE FUNCTION private.refresh_booking_notice();

-- 9시 전 수동 생성 중에 시간이 바뀌면 아직 교체할 초안이 없다. 기존 검증 트리거가
-- 수업을 잠근 후 요청 시작 시각과 현재 예약 시각을 비교한다. 외부 모델에 보내지 않는다.
ALTER TABLE public.outgoing_notifications ADD COLUMN IF NOT EXISTS source_scheduled_at timestamptz;
CREATE OR REPLACE FUNCTION private.verify_notice_schedule()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
BEGIN
  IF NEW.trigger_type='pre_session' AND NEW.ai_generated AND NOT EXISTS (
    SELECT 1 FROM public.sessions WHERE id=NEW.source_session_id AND scheduled_at=NEW.source_scheduled_at
  ) THEN
    RAISE SQLSTATE 'PT409' USING MESSAGE='예약 시각이 변경되어 다시 확인해야 합니다.';
  END IF;
  -- 검증에만 쓰는 값이므로 발송 기록에는 별도 사본을 남기지 않는다.
  NEW.source_scheduled_at := NULL;
  RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION private.verify_notice_schedule() FROM PUBLIC,anon,authenticated;
DROP TRIGGER IF EXISTS verify_notice_schedule ON public.outgoing_notifications;
CREATE TRIGGER verify_notice_schedule BEFORE INSERT ON public.outgoing_notifications
  FOR EACH ROW EXECUTE FUNCTION private.verify_notice_schedule();
COMMIT;
