-- 원등록자·동의 확인자·수업 작성자는 감사용으로 보존한다. 담당 변경은 센터 관리자만 할 수 있다.
BEGIN;
SET LOCAL lock_timeout = '5s';

ALTER TABLE public.member_profiles
  ADD COLUMN IF NOT EXISTS assigned_trainer_id uuid REFERENCES public.trainer_profiles(user_id);
CREATE INDEX IF NOT EXISTS member_assigned_trainer ON public.member_profiles(assigned_trainer_id);

-- 인수인계 이력은 앱에서 직접 삽입하거나 수정할 수 없다. 개인 연락처와 상담 내용을 복제하지 않는다.
CREATE TABLE IF NOT EXISTS private.member_handovers (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  center_id uuid NOT NULL REFERENCES public.centers(id),
  member_id uuid NOT NULL REFERENCES public.member_profiles(id),
  previous_trainer_id uuid NOT NULL REFERENCES public.trainer_profiles(user_id),
  next_trainer_id uuid NOT NULL REFERENCES public.trainer_profiles(user_id),
  actor_id uuid NOT NULL,
  contracts integer NOT NULL,
  remaining bigint NOT NULL,
  bookings integer NOT NULL,
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  CHECK (previous_trainer_id <> next_trainer_id)
);
CREATE INDEX IF NOT EXISTS handovers_center_date ON private.member_handovers(center_id,created_at DESC);
CREATE INDEX IF NOT EXISTS handovers_member_date ON private.member_handovers(member_id,created_at DESC);
ALTER TABLE private.member_handovers ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON private.member_handovers FROM PUBLIC, anon, authenticated;

-- 0046은 회원 수정 권한을 컬럼별로 제한한다. 신규 등록으로 담당자를 지정하는 우회도 막는다.
DROP POLICY IF EXISTS member_initial_assignment ON public.member_profiles;
CREATE POLICY member_initial_assignment ON public.member_profiles AS RESTRICTIVE FOR INSERT TO authenticated
  WITH CHECK (assigned_trainer_id IS NULL);
DROP POLICY IF EXISTS member_by_trainer ON public.member_profiles;
CREATE POLICY member_by_trainer ON public.member_profiles FOR ALL TO authenticated
  USING (public.current_user_role() = 'trainer' AND (
    coalesce(assigned_trainer_id, created_by_trainer_id) = (SELECT auth.uid())
    OR public.is_member_of_trainer(id)
  ));

-- 겸직 관리자는 센터 전체를 읽을 수 있다. 트레이너 업무 목록은 본인 담당으로 한정한다.
CREATE OR REPLACE VIEW public.v_trainer_members WITH (security_invoker=true) AS
SELECT m.* FROM public.member_profiles m
WHERE m.deleted_at IS NULL AND public.current_user_role() = 'trainer'
  AND (coalesce(m.assigned_trainer_id, m.created_by_trainer_id) = (SELECT auth.uid())
       OR public.is_member_of_trainer(m.id));
REVOKE ALL ON public.v_trainer_members FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.v_trainer_members TO authenticated;

-- 다른 담당자로 넘어간 뒤 과거 계약을 되살리거나 새 계약을 만들어 접근권을 되찾지 못하게 한다.
-- 회원 행을 먼저 잠가 동시에 들어온 등록과 인계가 엇갈리지 않게 한다.
CREATE OR REPLACE FUNCTION private.check_contract_center() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE
  profile public.member_profiles%ROWTYPE;
BEGIN
  IF auth.uid() IS NULL THEN RETURN NEW; END IF;
  IF TG_OP = 'UPDATE' AND NEW.deleted_at IS NOT NULL
    AND (OLD.member_id, OLD.trainer_id, OLD.center_id) IS NOT DISTINCT FROM
        (NEW.member_id, NEW.trainer_id, NEW.center_id) THEN RETURN NEW; END IF;
  SELECT * INTO profile FROM public.member_profiles WHERE id = NEW.member_id FOR SHARE;
  IF NOT FOUND OR profile.deleted_at IS NOT NULL
     OR (profile.assigned_trainer_id IS NOT NULL AND profile.assigned_trainer_id <> NEW.trainer_id)
     OR NOT EXISTS (
       SELECT 1 FROM public.trainer_profiles t
       WHERE t.user_id = NEW.trainer_id AND t.deleted_at IS NULL
         AND t.center_id IS NOT DISTINCT FROM profile.center_id
         AND (t.center_id IS NOT NULL OR profile.created_by_trainer_id = t.user_id)
         AND (NEW.center_id IS NULL OR NEW.center_id = t.center_id)
     ) THEN
    RAISE EXCEPTION '회원과 담당 트레이너의 소속을 확인해 주세요.' USING ERRCODE = '42501';
  END IF;
  RETURN NEW;
END;
$$;
DROP TRIGGER IF EXISTS contract_center_guard ON public.pt_contracts;
CREATE TRIGGER contract_center_guard BEFORE INSERT OR UPDATE OF trainer_id,member_id,center_id,deleted_at
  ON public.pt_contracts FOR EACH ROW EXECUTE FUNCTION private.check_contract_center();

-- 이전 담당자는 이미 발송한 내역만 보존하며, 보류한 안내를 다시 발송할 수 없다.
DROP POLICY IF EXISTS notif_assignment ON public.outgoing_notifications;
CREATE POLICY notif_assignment ON public.outgoing_notifications AS RESTRICTIVE FOR ALL TO authenticated
  USING (status = 'sent' OR EXISTS (
    SELECT 1 FROM public.member_profiles m WHERE m.id = target_member_id
      AND (m.assigned_trainer_id IS NULL OR m.assigned_trainer_id = trainer_id)
  ))
  WITH CHECK (EXISTS (
    SELECT 1 FROM public.member_profiles m WHERE m.id = target_member_id
      AND (m.assigned_trainer_id IS NULL OR m.assigned_trainer_id = trainer_id)
  ));

-- 계약이 없는 회원도 인계 후에는 새 담당자가 기존 미확인 동의를 확인할 수 있다.
CREATE OR REPLACE FUNCTION public.require_offline_consent_confirmation()
RETURNS trigger LANGUAGE plpgsql SET search_path = '' AS $$
BEGIN
  IF auth.uid() IS NULL THEN RETURN NEW; END IF;
  IF TG_OP = 'UPDATE' THEN
    IF NEW.offline_consent_confirmed_at IS NOT DISTINCT FROM OLD.offline_consent_confirmed_at
       AND NEW.offline_consent_confirmed_by IS NOT DISTINCT FROM OLD.offline_consent_confirmed_by THEN
      RETURN NEW;
    END IF;
    IF OLD.offline_consent_confirmed_at IS NOT NULL THEN
      RAISE EXCEPTION '기존 동의 확인 기록은 변경할 수 없습니다.' USING ERRCODE = '42501';
    END IF;
  END IF;
  IF public.current_user_role() IS DISTINCT FROM 'trainer' OR
     (coalesce(NEW.assigned_trainer_id, NEW.created_by_trainer_id) IS DISTINCT FROM auth.uid() AND NOT public.is_member_of_trainer(NEW.id)) THEN
    RAISE EXCEPTION '담당 트레이너가 확인해 주세요.' USING ERRCODE = '42501';
  END IF;
  IF NEW.offline_consent_confirmed_at IS NULL OR NEW.offline_consent_confirmed_at > now() + interval '5 minutes' THEN
    RAISE EXCEPTION '회원 본인에게 개인정보 수집·이용 동의를 받았는지 확인해 주세요.' USING ERRCODE = '23514';
  END IF;
  NEW.offline_consent_confirmed_at := now();
  NEW.offline_consent_confirmed_by := auth.uid();
  RETURN NEW;
END;
$$;

-- 확인 화면과 실행 시 같은 계약·수업 집계를 사용한다. A→B→A가 되어도 옛 화면으로 다시 넘길 수 없다.
CREATE OR REPLACE FUNCTION private.handover_summary(p_member_id uuid)
RETURNS jsonb LANGUAGE sql STABLE SET search_path = '' AS $$
  WITH contracts AS (
    SELECT c.id,c.trainer_id,c.center_id,c.total_sessions FROM public.pt_contracts c
    WHERE c.member_id=p_member_id AND c.deleted_at IS NULL
  ), lessons AS (
    SELECT s.id,s.status,s.scheduled_at,s.contract_id FROM public.sessions s
    JOIN contracts c ON c.id=s.contract_id
  )
  SELECT jsonb_build_object(
    'contracts',(SELECT count(*) FROM contracts),
    'remaining',coalesce((SELECT sum(total_sessions) FROM contracts),0)
        - (SELECT count(*) FROM lessons WHERE status IN ('done','no_show','late_cancel')),
    'bookings',(SELECT count(*) FROM lessons WHERE status IN ('requested','scheduled')),
    'mixed',EXISTS (SELECT 1 FROM contracts c
      WHERE c.trainer_id <> coalesce(m.assigned_trainer_id,m.created_by_trainer_id)
         OR (c.center_id IS NOT NULL AND c.center_id IS DISTINCT FROM m.center_id)),
    'revision',md5(jsonb_build_array(
      m.name,m.center_id,m.assigned_trainer_id,m.user_id,
      (SELECT h.id FROM private.member_handovers h WHERE h.member_id=m.id ORDER BY h.created_at DESC LIMIT 1),
      (SELECT jsonb_agg(c ORDER BY c.id) FROM contracts c),
      (SELECT jsonb_agg(s ORDER BY s.id) FROM lessons s)
    )::text)
  )
  FROM public.member_profiles m WHERE m.id=p_member_id;
$$;
REVOKE ALL ON FUNCTION private.handover_summary(uuid) FROM PUBLIC, anon, authenticated;

-- 클라이언트가 센터를 지정하지 않는다. 담당자 식별에 필요한 이름과 연락처 끝자리만 보낸다.
CREATE OR REPLACE FUNCTION public.admin_handover_overview()
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' AS $$
DECLARE
  center uuid := public.current_admin_center_id();
BEGIN
  IF center IS NULL THEN
    RAISE SQLSTATE 'PT403' USING MESSAGE = '소속 센터의 관리자만 인수인계할 수 있습니다.';
  END IF;
  RETURN jsonb_build_object(
    'trainers', ARRAY(
      SELECT jsonb_build_object('id',t.user_id,'name',t.name,'suffix',right(t.phone,4))
      FROM public.trainer_profiles t WHERE t.center_id=center AND t.deleted_at IS NULL
      ORDER BY t.name,t.user_id
    ),
    'members', ARRAY(
      SELECT jsonb_build_object('id',m.id,'name',m.name,'suffix',right(m.phone,4),
          'trainer_id',t.user_id,'trainer',t.name,'linked',m.user_id IS NOT NULL)
        || private.handover_summary(m.id)
      FROM public.member_profiles m JOIN public.trainer_profiles t
        ON t.user_id=coalesce(m.assigned_trainer_id,m.created_by_trainer_id)
      WHERE m.center_id=center AND m.deleted_at IS NULL AND t.center_id=center
      ORDER BY m.name,m.id
    ),
    'history', ARRAY(
      SELECT jsonb_build_object('name',m.name,'previous',a.name,'next',b.name,
        'actor',coalesce(admin.name,'이전 관리자'),'created_at',h.created_at,
        'contracts',h.contracts,'remaining',h.remaining,'bookings',h.bookings)
      FROM private.member_handovers h
      JOIN public.member_profiles m ON m.id=h.member_id AND m.center_id=center
      JOIN public.trainer_profiles a ON a.user_id=h.previous_trainer_id
      JOIN public.trainer_profiles b ON b.user_id=h.next_trainer_id
      LEFT JOIN public.admin_profiles admin ON admin.user_id=h.actor_id AND admin.center_id=center
      WHERE h.center_id=center ORDER BY h.created_at DESC LIMIT 50
    )
  );
END;
$$;

-- 계약만 넘겨도 기존 정책은 과거 측정·사진·개인 운동까지 허용한다. 날짜는 사용자가
-- 입력할 수 있으므로 인계 직전의 식별자만 분리한다. 회원 자신의 열람 범위는 그대로 둔다.
CREATE TABLE IF NOT EXISTS private.handover_exclusions (
  kind text NOT NULL,
  record_id uuid NOT NULL,
  PRIMARY KEY (kind,record_id)
);
ALTER TABLE private.handover_exclusions ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON private.handover_exclusions FROM PUBLIC,anon,authenticated;

CREATE OR REPLACE FUNCTION private.current_assignment_record(p_kind text, p_record uuid)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$
  SELECT NOT EXISTS (
    SELECT 1 FROM private.handover_exclusions WHERE kind=p_kind AND record_id=p_record
  );
$$;
REVOKE ALL ON FUNCTION private.current_assignment_record(text,uuid) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION private.current_assignment_record(text,uuid) TO authenticated;

-- 기존 작성·열람 조건에 추가하는 제한이다. 영상의 구간별 코멘트도 원본 영상 정책을 따른다.
DO $$
DECLARE
  target text;
BEGIN
  FOREACH target IN ARRAY ARRAY['body_assessments','body_measurements',
                                'self_workout_logs','class_videos'] LOOP
    EXECUTE format('DROP POLICY IF EXISTS assignment_history ON public.%I',target);
    EXECUTE format('CREATE POLICY assignment_history ON public.%I AS RESTRICTIVE FOR ALL TO authenticated
      USING (member_id = public.current_member_profile_id() OR private.current_assignment_record(%L,id))',
      target,target);
  END LOOP;
END;
$$;

-- 의학적 특이사항을 임의로 해제하지 않는다. 새 담당자가 재확인한 항목은 별도로 등록한다.
ALTER TABLE public.member_conditions ADD COLUMN IF NOT EXISTS archived_on_handover boolean NOT NULL DEFAULT false;
DROP INDEX IF EXISTS public.idx_member_conditions_unique_active;
CREATE UNIQUE INDEX idx_member_conditions_unique_active ON public.member_conditions(member_id,code)
  WHERE active AND code <> 'custom' AND NOT archived_on_handover;
DROP POLICY IF EXISTS assignment_history ON public.member_conditions;
CREATE POLICY assignment_history ON public.member_conditions AS RESTRICTIVE FOR ALL TO authenticated
  USING (member_id = public.current_member_profile_id() OR NOT archived_on_handover)
  WITH CHECK (NOT archived_on_handover);

DROP POLICY IF EXISTS assignment_files ON storage.objects;
CREATE POLICY assignment_files ON storage.objects AS RESTRICTIVE FOR ALL TO authenticated
  USING (bucket_id NOT IN ('class-videos','body-photos')
    OR (storage.foldername(name))[1] = public.current_member_profile_id()::text
    OR private.current_assignment_record('storage',id));

-- 대화 상대라는 이유만으로 상대의 폴더 전체를 열 수 없도록 실제 메시지 수신자를 확인한다.
-- 수신자가 읽음 표시 이외의 값(특히 사진 경로)을 바꿔 다른 첨부를 연결하지 못하게 한다.
REVOKE UPDATE ON public.messages FROM authenticated;
GRANT UPDATE(read_at) ON public.messages TO authenticated;
CREATE INDEX IF NOT EXISTS messages_image_path ON public.messages(image_path) WHERE image_path IS NOT NULL;
DROP POLICY IF EXISTS chat_images_select ON storage.objects;
CREATE POLICY chat_images_select ON storage.objects FOR SELECT TO authenticated
  USING (bucket_id='chat-images' AND (
    (storage.foldername(name))[1] = (SELECT auth.uid())::text
    OR EXISTS (
      SELECT 1 FROM public.messages chat WHERE chat.image_path=objects.name
        AND chat.sender_id::text=(storage.foldername(objects.name))[1]
        AND chat.receiver_id=(SELECT auth.uid())
    )
  ));

CREATE OR REPLACE FUNCTION private.exclude_prior_records(p_member uuid)
RETURNS void LANGUAGE plpgsql SET search_path = '' AS $$
BEGIN
  INSERT INTO private.handover_exclusions(kind,record_id)
    SELECT 'body_assessments',id FROM public.body_assessments WHERE member_id=p_member
    UNION ALL SELECT 'body_measurements',id FROM public.body_measurements WHERE member_id=p_member
    UNION ALL SELECT 'self_workout_logs',id FROM public.self_workout_logs WHERE member_id=p_member
    UNION ALL SELECT 'class_videos',id FROM public.class_videos WHERE member_id=p_member
    UNION ALL SELECT 'storage',id FROM storage.objects
      WHERE bucket_id IN ('class-videos','body-photos') AND name LIKE p_member::text || '/%'
    ON CONFLICT DO NOTHING;
END;
$$;
REVOKE ALL ON FUNCTION private.exclude_prior_records(uuid) FROM PUBLIC,anon,authenticated;

-- 회원 카드의 개인 메모는 원래부터 작성자만 본다. 수업·특이사항에 붙어 있던 전용 메모도
-- 이전 담당자 소유로 분리해 보존한다. 수업 내용과 원래 작성자 자체는 바꾸지 않는다.
CREATE OR REPLACE FUNCTION private.keep_trainer_notes(p_member uuid, p_trainer uuid)
RETURNS void LANGUAGE plpgsql SET search_path = '' AS $$
BEGIN
  -- 원본을 옮겨 적고 비우는 사이에 다른 화면에서 수정한 메모를 잃지 않게 한다.
  PERFORM 1 FROM public.session_records r JOIN public.sessions s ON s.id=r.session_id
    JOIN public.pt_contracts c ON c.id=s.contract_id
    WHERE c.member_id=p_member AND c.deleted_at IS NULL FOR UPDATE OF r;
  PERFORM 1 FROM public.member_conditions WHERE member_id=p_member FOR UPDATE;
  INSERT INTO public.member_notes(member_id, trainer_id, content, source_session_id)
    SELECT p_member,p_trainer,r.next_memo,s.id
    FROM public.session_records r JOIN public.sessions s ON s.id=r.session_id
    JOIN public.pt_contracts c ON c.id=s.contract_id
    WHERE c.member_id=p_member AND c.deleted_at IS NULL AND nullif(r.next_memo,'') IS NOT NULL;
  UPDATE public.session_records r SET next_memo=NULL
    FROM public.sessions s JOIN public.pt_contracts c ON c.id=s.contract_id
    WHERE s.id=r.session_id AND c.member_id=p_member AND c.deleted_at IS NULL AND r.next_memo IS NOT NULL;

  INSERT INTO public.member_notes(member_id,trainer_id,content)
    SELECT p_member,p_trainer,'[체형 특이사항] ' || trainer_note
    FROM public.member_conditions WHERE member_id=p_member AND NOT archived_on_handover
      AND nullif(trainer_note,'') IS NOT NULL;
  UPDATE public.member_conditions SET trainer_note=NULL, archived_on_handover=true
    WHERE member_id=p_member AND NOT archived_on_handover;

  INSERT INTO public.member_notes(member_id,trainer_id,content)
    SELECT p_member,p_trainer,'[계약 메모] ' || memo FROM public.pt_contracts
    WHERE member_id=p_member AND deleted_at IS NULL AND nullif(memo,'') IS NOT NULL;
END;
$$;
REVOKE ALL ON FUNCTION private.keep_trainer_notes(uuid,uuid) FROM PUBLIC,anon,authenticated;

-- 하나의 호출로 계약·선점·권한·이력을 함께 변경한다. 별도로 커밋되는 중간 단계가 없다.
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
  UPDATE public.outgoing_notifications SET status='canceled'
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
  RETURN event_id;
EXCEPTION
  WHEN exclusion_violation THEN
    RAISE SQLSTATE 'PT409' USING MESSAGE = '새 담당자의 수업과 겹칩니다. 예약 시간을 먼저 조정해 주세요.';
  WHEN lock_not_available OR deadlock_detected THEN
    RAISE SQLSTATE 'PT409' USING MESSAGE = '다른 작업이 진행 중입니다. 잠시 후 새로고침해 주세요.';
END;
$$;

REVOKE ALL ON FUNCTION public.admin_handover_overview(), public.handover_member(uuid,uuid,uuid,text)
  FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.admin_handover_overview(), public.handover_member(uuid,uuid,uuid,text)
  TO authenticated;
NOTIFY pgrst, 'reload schema';
COMMIT;
