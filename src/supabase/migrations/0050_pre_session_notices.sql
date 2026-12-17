-- 수업 한 건에 유효한 전날 안내는 하나다. 직접 취소·발송한 안내는 인계 후에도 다시 만들지 않는다.
BEGIN;
SET LOCAL lock_timeout = '5s';

ALTER TABLE public.outgoing_notifications
  ADD COLUMN IF NOT EXISTS replaced_on_handover boolean NOT NULL DEFAULT false;
ALTER TABLE public.outgoing_notifications DROP CONSTRAINT IF EXISTS notice_replacement_scope;
ALTER TABLE public.outgoing_notifications ADD CONSTRAINT notice_replacement_scope CHECK (
  NOT replaced_on_handover OR
  (trigger_type='pre_session' AND source_session_id IS NOT NULL AND status='canceled' AND sent_at IS NULL)
);

-- 기존 취소 건은 사유를 추측하지 않는다. 인계 시 명시적으로 교체한 행만 중복 검사에서 제외한다.
DROP INDEX IF EXISTS public.uq_notif_pre_session;
CREATE UNIQUE INDEX uq_notif_pre_session ON public.outgoing_notifications(source_session_id)
  WHERE trigger_type='pre_session' AND NOT replaced_on_handover;

-- 본인이 작성한 초안도 앱에서 인계 처리하거나, 발송·취소 후 되살려 다시 보낼 수 없다.
DROP POLICY IF EXISTS notice_create_guard ON public.outgoing_notifications;
CREATE POLICY notice_create_guard ON public.outgoing_notifications AS RESTRICTIVE FOR INSERT TO authenticated
  WITH CHECK (NOT replaced_on_handover AND
    (trigger_type <> 'pre_session' OR (status='draft' AND approved_at IS NULL AND sent_at IS NULL)));
DROP POLICY IF EXISTS notice_review_guard ON public.outgoing_notifications;
CREATE POLICY notice_review_guard ON public.outgoing_notifications AS RESTRICTIVE FOR UPDATE TO authenticated
  USING (trigger_type <> 'pre_session' OR status IN ('draft','approved'))
  WITH CHECK (NOT replaced_on_handover);
DROP POLICY IF EXISTS notice_delete_guard ON public.outgoing_notifications;
CREATE POLICY notice_delete_guard ON public.outgoing_notifications AS RESTRICTIVE FOR DELETE TO authenticated
  USING (trigger_type <> 'pre_session');

-- 수동 AI 생성이 오래 걸리는 동안 담당자·수업이 바뀌어도 이전 담당자에게 새 초안을 남기지 않는다.
-- 취소는 일정이 바뀐 후에도 가능해야 하며 회원의 읽음 처리는 이 트리거의 대상이 아니다.
CREATE OR REPLACE FUNCTION private.check_pre_session_notice()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
BEGIN
  IF TG_OP = 'UPDATE' THEN
    IF OLD.trigger_type <> 'pre_session' AND NEW.trigger_type <> 'pre_session' THEN RETURN NEW; END IF;
    IF (OLD.trigger_type, OLD.source_session_id, OLD.trainer_id, OLD.target_member_id)
       IS DISTINCT FROM (NEW.trigger_type, NEW.source_session_id, NEW.trainer_id, NEW.target_member_id)
       OR OLD.status IN ('sent','canceled') THEN
      RAISE SQLSTATE 'PT409' USING MESSAGE = '이미 처리된 안내이거나 수업 정보가 변경됐습니다.';
    END IF;
    IF NEW.status='canceled' THEN RETURN NEW; END IF;
  END IF;
  IF NEW.trigger_type <> 'pre_session' THEN RETURN NEW; END IF;

  -- 인계 쪽은 회원부터 잠근다. 검수 중에는 반대 순서의 잠금을 기다리지 않고 재조회를 요청한다.
  PERFORM 1 FROM public.member_profiles m
    WHERE m.id=NEW.target_member_id AND m.deleted_at IS NULL FOR SHARE NOWAIT;
  IF NOT FOUND THEN
    RAISE SQLSTATE 'PT409' USING MESSAGE = '회원 정보를 확인해 주세요.';
  END IF;
  -- 기존 예약 화면은 한국에서 입력한 날짜와 시각을 UTC 열에 그대로 보관한다.
  -- 현재 날짜만 한국 기준으로 계산해야 야간 수업이 다음 날로 넘어가지 않는다.
  PERFORM 1 FROM public.sessions s
    JOIN public.pt_contracts c ON c.id=s.contract_id
    JOIN public.trainer_profiles t ON t.user_id=c.trainer_id
    WHERE s.id=NEW.source_session_id AND s.status='scheduled'
      AND c.trainer_id=NEW.trainer_id AND c.member_id=NEW.target_member_id
      AND c.deleted_at IS NULL AND t.deleted_at IS NULL
      AND (s.scheduled_at AT TIME ZONE 'UTC')::date=(now() AT TIME ZONE 'Asia/Seoul')::date+1
    FOR SHARE OF c,s,t NOWAIT;
  IF NOT FOUND THEN
    RAISE SQLSTATE 'PT409' USING MESSAGE = '담당자와 내일 확정된 수업을 다시 확인해 주세요.';
  END IF;
  RETURN NEW;
EXCEPTION WHEN lock_not_available THEN
  RAISE SQLSTATE 'PT409' USING MESSAGE = '일정이나 담당자를 변경하고 있습니다. 잠시 후 다시 확인해 주세요.';
END;
$$;
REVOKE ALL ON FUNCTION private.check_pre_session_notice() FROM PUBLIC,anon,authenticated;
DROP TRIGGER IF EXISTS guard_pre_session_notice ON public.outgoing_notifications;
CREATE TRIGGER guard_pre_session_notice
  BEFORE INSERT OR UPDATE OF trigger_type,source_session_id,trainer_id,target_member_id,status,
    replaced_on_handover,content,approved_at,sent_at ON public.outgoing_notifications
  FOR EACH ROW EXECUTE FUNCTION private.check_pre_session_notice();

-- '모두 발송' 확인 창을 연 뒤 한 건이라도 인계·발송됐으면 전체를 되돌린다.
-- 호출자 권한으로만 실행하며 기존 검수·발송 정책을 그대로 적용한다.
CREATE OR REPLACE FUNCTION public.send_reviewed_notices(p_ids uuid[])
RETURNS void LANGUAGE plpgsql SECURITY INVOKER SET search_path = '' AS $$
DECLARE
  sent_count integer;
BEGIN
  IF coalesce(cardinality(p_ids),0)=0 THEN RETURN; END IF;
  UPDATE public.outgoing_notifications
    SET status='sent',approved_at=now(),sent_at=now(),send_channel='in_app'
    WHERE id=ANY(p_ids) AND trainer_id=auth.uid() AND status='draft';
  GET DIAGNOSTICS sent_count = ROW_COUNT;
  IF sent_count <> cardinality(p_ids) THEN
    RAISE SQLSTATE 'PT409' USING MESSAGE = '검수 목록이 변경되어 발송하지 않았습니다.';
  END IF;
END;
$$;
REVOKE ALL ON FUNCTION public.send_reviewed_notices(uuid[]) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.send_reviewed_notices(uuid[]) TO authenticated;

-- 수업별 중복 검사는 이전 담당자가 보낸 안내나 직접 취소한 안내까지 포함한다.
-- 새 담당자에게 이전 본문, 검수 이력, 작성자의 정보는 반환하지 않는다.
CREATE OR REPLACE FUNCTION public.pre_session_candidate(p_member_id uuid, p_session_id uuid DEFAULT NULL)
RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$
  SELECT jsonb_build_object('id',s.id,'scheduled_at',s.scheduled_at,'already_handled',EXISTS(
    SELECT 1 FROM public.outgoing_notifications n
    WHERE n.source_session_id=s.id AND n.trigger_type='pre_session' AND NOT n.replaced_on_handover
  ))
  FROM public.sessions s JOIN public.pt_contracts c ON c.id=s.contract_id
    JOIN public.member_profiles m ON m.id=c.member_id
    JOIN public.trainer_profiles t ON t.user_id=c.trainer_id
  WHERE c.trainer_id=auth.uid() AND c.member_id=p_member_id AND (p_session_id IS NULL OR s.id=p_session_id)
    AND c.deleted_at IS NULL AND m.deleted_at IS NULL AND t.deleted_at IS NULL
    AND s.status='scheduled'
    AND (s.scheduled_at AT TIME ZONE 'UTC')::date=(now() AT TIME ZONE 'Asia/Seoul')::date+1
  ORDER BY s.scheduled_at,s.id LIMIT 1;
$$;
REVOKE ALL ON FUNCTION public.pre_session_candidate(uuid,uuid) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.pre_session_candidate(uuid,uuid) TO authenticated;

-- 오전 일괄 작업과 인계 직후의 보충 작업이 같은 대상 선정과 서식을 쓴다.
-- 오전 9시 전 인계는 이미 만들어 둔 초안만 교체한다. 나머지는 정기 작업에서 처리한다.
CREATE OR REPLACE FUNCTION private.enqueue_member_notices(p_member uuid, p_handover boolean)
RETURNS integer LANGUAGE plpgsql SET search_path = '' AS $$
DECLARE
  local_now timestamp := now() AT TIME ZONE 'Asia/Seoul';
  tomorrow date := local_now::date + 1;
  added integer;
BEGIN
  -- 인계와 동시에 시작된 경우 회원 잠금을 얻은 뒤 최신 계약을 다시 조회한다.
  PERFORM 1 FROM public.member_profiles WHERE id=p_member AND deleted_at IS NULL FOR SHARE;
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
  WHERE c.member_id=p_member AND c.deleted_at IS NULL AND m.deleted_at IS NULL AND t.deleted_at IS NULL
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
REVOKE ALL ON FUNCTION private.enqueue_member_notices(uuid,boolean) FROM PUBLIC,anon,authenticated;

-- 기존 pg_cron의 작업 이름과 신규 적재 건수 반환 방식을 유지한다.
CREATE OR REPLACE FUNCTION public.enqueue_pre_session_notices()
RETURNS integer LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE
  member uuid;
  added integer := 0;
  tomorrow date := (now() AT TIME ZONE 'Asia/Seoul')::date + 1;
BEGIN
  FOR member IN
    SELECT DISTINCT c.member_id FROM public.sessions s JOIN public.pt_contracts c ON c.id=s.contract_id
    WHERE s.status='scheduled' AND c.deleted_at IS NULL
      AND s.scheduled_at >= (tomorrow::timestamp AT TIME ZONE 'UTC')
      AND s.scheduled_at < ((tomorrow+1)::timestamp AT TIME ZONE 'UTC')
    ORDER BY c.member_id
  LOOP
    added := added + private.enqueue_member_notices(member,false);
  END LOOP;
  RETURN added;
END;
$$;
REVOKE ALL ON FUNCTION public.enqueue_pre_session_notices() FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.enqueue_pre_session_notices() TO service_role;

-- 0049의 권한, 잠금, 일정 충돌 검사와 이력 처리는 유지하고 취소 사유와 재적재를 같은 트랜잭션에 둔다.
CREATE OR REPLACE FUNCTION public.handover_member(
  p_member_id uuid, p_previous_id uuid, p_next_id uuid, p_revision text
) RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' SET lock_timeout = '5s' AS $$
DECLARE
  center uuid;
  profile public.member_profiles%ROWTYPE;
  summary jsonb;
  event_id uuid;
  trainer_count integer;
BEGIN
  SELECT center_id INTO center FROM public.admin_profiles
    WHERE user_id=auth.uid() AND deleted_at IS NULL FOR SHARE;
  IF center IS NULL THEN
    RAISE SQLSTATE 'PT403' USING MESSAGE = '센터 관리자만 인수인계할 수 있습니다.';
  END IF;
  IF p_previous_id IS NULL OR p_next_id IS NULL OR p_previous_id=p_next_id THEN
    RAISE SQLSTATE 'PT400' USING MESSAGE = '현재 담당자와 다른 트레이너를 선택해 주세요.';
  END IF;
  SELECT * INTO profile FROM public.member_profiles
    WHERE id=p_member_id AND center_id=center AND deleted_at IS NULL FOR UPDATE;
  IF NOT FOUND THEN
    RAISE SQLSTATE 'PT403' USING MESSAGE = '센터 소속 회원을 확인해 주세요.';
  END IF;
  IF coalesce(profile.assigned_trainer_id,profile.created_by_trainer_id) <> p_previous_id THEN
    RAISE SQLSTATE 'PT409' USING MESSAGE = '담당자가 이미 변경됐습니다. 목록을 새로고침해 주세요.';
  END IF;
  -- 퇴사한 담당자의 회원도 넘길 수 있지만 수신자는 활동 중이어야 한다.
  PERFORM 1 FROM public.trainer_profiles
    WHERE center_id=center AND (user_id=p_previous_id OR (user_id=p_next_id AND deleted_at IS NULL))
    ORDER BY user_id FOR SHARE;
  GET DIAGNOSTICS trainer_count = ROW_COUNT;
  IF trainer_count <> 2 THEN
    RAISE SQLSTATE 'PT403' USING MESSAGE = '같은 센터의 활동 중인 트레이너를 선택해 주세요.';
  END IF;

  PERFORM 1 FROM public.pt_contracts WHERE member_id=p_member_id ORDER BY id FOR UPDATE;
  -- 기존 예약 화면은 한국에서 입력한 날짜와 시각을 UTC 열에 그대로 보관한다.
  -- 현재 날짜만 한국 기준으로 계산해야 야간 수업이 다음 날로 넘어가지 않는다.
  PERFORM 1 FROM public.sessions s JOIN public.pt_contracts c ON c.id=s.contract_id
    WHERE c.member_id=p_member_id AND c.deleted_at IS NULL ORDER BY s.id FOR UPDATE OF s;
  summary := private.handover_summary(p_member_id);
  IF summary->>'revision' IS DISTINCT FROM p_revision THEN
    RAISE SQLSTATE 'PT409' USING MESSAGE = '회원의 계약이나 예약이 바뀌었습니다. 목록을 새로고침해 주세요.';
  END IF;
  IF (summary->>'mixed')::boolean THEN
    RAISE SQLSTATE 'PT422' USING MESSAGE = '계약별 담당자 또는 센터가 달라 일괄 인계할 수 없습니다.';
  END IF;

  -- 예약과 일정 조정이 동시에 이루어져도 0044의 배제 제약에서 마지막으로 검사한다.
  IF EXISTS (
    SELECT 1 FROM private.booking_slots a JOIN private.booking_slots b
      ON a.occupied_at && b.occupied_at
    WHERE a.member_id=p_member_id AND a.trainer_id=p_previous_id AND b.trainer_id=p_next_id
      AND a.contract_id IN (SELECT id FROM public.pt_contracts WHERE member_id=p_member_id AND deleted_at IS NULL)
  ) THEN
    RAISE SQLSTATE 'PT409' USING MESSAGE = '새 담당자의 수업과 겹칩니다. 예약 시간을 먼저 조정해 주세요.';
  END IF;

  -- 기존 담당자 서명이나 개인 초안이 새 담당자의 이름으로 발송되지 않게 한다.
  UPDATE public.outgoing_notifications SET status='canceled',
    replaced_on_handover=(trigger_type='pre_session' AND source_session_id IS NOT NULL AND sent_at IS NULL)
    WHERE trainer_id=p_previous_id AND target_member_id=p_member_id AND status IN ('draft','approved');
  PERFORM private.keep_trainer_notes(p_member_id,p_previous_id);
  PERFORM private.exclude_prior_records(p_member_id);
  UPDATE public.member_profiles SET assigned_trainer_id=p_next_id,
    invite_code=CASE WHEN user_id IS NULL THEN upper(substr(md5(gen_random_uuid()::text),1,8)) ELSE invite_code END
    WHERE id=p_member_id;
  -- 세션을 복제할 필요가 없다. 같은 계약을 유지해야 잔여 횟수가 이중 차감되지 않는다.
  UPDATE public.pt_contracts SET trainer_id=p_next_id, memo=NULL
    WHERE member_id=p_member_id AND deleted_at IS NULL AND trainer_id=p_previous_id;
  INSERT INTO private.member_handovers(center_id,member_id,previous_trainer_id,next_trainer_id,
      actor_id,contracts,remaining,bookings)
    VALUES(center,p_member_id,p_previous_id,p_next_id,auth.uid(),
      (summary->>'contracts')::integer,(summary->>'remaining')::bigint,(summary->>'bookings')::integer)
    RETURNING id INTO event_id;
  -- 이전 초안과 승인 기록은 그대로 보관하고 새 담당자의 기본 문안은 검수부터 다시 받는다.
  PERFORM private.enqueue_member_notices(p_member_id,true);
  RETURN event_id;
EXCEPTION
  WHEN exclusion_violation THEN
    RAISE SQLSTATE 'PT409' USING MESSAGE = '새 담당자의 수업과 겹칩니다. 예약 시간을 먼저 조정해 주세요.';
  WHEN lock_not_available OR deadlock_detected THEN
    RAISE SQLSTATE 'PT409' USING MESSAGE = '다른 작업이 진행 중입니다. 잠시 후 새로고침해 주세요.';
END;
$$;

NOTIFY pgrst, 'reload schema';
COMMIT;
