-- 계정·수업 이력을 보존하면서 해당 센터가 중지한 트레이너만 복귀시킨다.
BEGIN;
SET LOCAL lock_timeout = '5s';

CREATE TABLE IF NOT EXISTS private.center_trainer_pauses (
  trainer_id uuid PRIMARY KEY REFERENCES public.trainer_profiles(user_id) ON DELETE CASCADE,
  center_id uuid NOT NULL REFERENCES public.centers(id),
  paused_by uuid NOT NULL DEFAULT auth.uid(),
  paused_at timestamptz NOT NULL DEFAULT now()
);
ALTER TABLE private.center_trainer_pauses ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON private.center_trainer_pauses FROM PUBLIC,anon,authenticated;

-- 회원 수는 중복 계약을 한 명으로 센다. 잔여 횟수와 무관하게 아직 처리하지 않은 수업도 따로 센다.
CREATE OR REPLACE FUNCTION private.trainer_workload(p_trainer uuid, p_center uuid)
RETURNS TABLE(active_members bigint, open_sessions bigint)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $$
  SELECT count(DISTINCT v.member_id) FILTER (
           WHERE v.remaining_sessions>0 AND (v.end_date IS NULL OR v.end_date>=(now() AT TIME ZONE 'Asia/Seoul')::date)
         ), count(s.id)
  FROM public.v_contract_status v
  JOIN public.member_profiles m ON m.id=v.member_id
  LEFT JOIN public.sessions s ON s.contract_id=v.contract_id AND s.status IN ('requested','scheduled')
  WHERE v.trainer_id=p_trainer AND (p_center IS NULL OR m.center_id=p_center)
$$;
REVOKE ALL ON FUNCTION private.trainer_workload(uuid,uuid) FROM PUBLIC,anon,authenticated;

-- 계약을 한 번도 받지 않은 신규 직원도 보이도록 소속을 기준으로 조회한다.
CREATE OR REPLACE FUNCTION public.center_trainers(p_center_id uuid)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $$
BEGIN
  PERFORM private.require_center_manager(p_center_id);
  RETURN jsonb_build_object(
    'center_name',(SELECT name FROM public.centers WHERE id=p_center_id),
    'trainers',(
    SELECT coalesce(jsonb_agg(jsonb_build_object(
      'id', t.user_id, 'name', t.name, 'phone', t.phone, 'paused', p.trainer_id IS NOT NULL,
      'is_manager', EXISTS (SELECT 1 FROM public.admin_profiles a WHERE a.user_id=t.user_id AND a.deleted_at IS NULL),
      'active_members', w.active_members, 'open_sessions', w.open_sessions,
      'hours', (SELECT coalesce(jsonb_agg(jsonb_build_object('weekday', h.weekday,
        'start_minute', h.start_minute,'end_minute', h.end_minute) ORDER BY h.weekday),'[]'::jsonb)
        FROM public.trainer_working_hours h WHERE h.trainer_id=t.user_id)
    ) ORDER BY p.trainer_id IS NOT NULL,t.name,t.user_id),'[]'::jsonb)
    FROM public.trainer_profiles t
    LEFT JOIN private.center_trainer_pauses p ON p.trainer_id=t.user_id AND p.center_id=t.center_id
      AND p.paused_at=t.deleted_at
    CROSS JOIN LATERAL private.trainer_workload(t.user_id,p_center_id) w
    WHERE t.center_id=p_center_id AND (t.deleted_at IS NULL OR p.trainer_id IS NOT NULL)
  ));
END
$$;

-- 전화번호와 표시 이름만 허용한다. 인증 이메일·관리자 프로필·근무 시간은 별도로 관리한다.
CREATE OR REPLACE FUNCTION public.center_edit_trainer(
  p_center_id uuid,p_trainer_id uuid,p_name text,p_phone text
) RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE
  label text := btrim(p_name);
  phone_number text := nullif(btrim(p_phone),'');
BEGIN
  PERFORM private.require_center_manager(p_center_id);
  IF label IS NULL OR length(label) NOT BETWEEN 1 AND 50 OR label ~ '[[:cntrl:]]'
     OR (phone_number IS NOT NULL AND (phone_number !~ '^[+]?[0-9 ()-]{7,24}$'
       OR length(regexp_replace(phone_number,'[^0-9]','','g')) NOT BETWEEN 7 AND 15)) THEN
    RAISE EXCEPTION '이름과 연락처를 확인해 주세요.' USING ERRCODE='22023';
  END IF;
  UPDATE public.trainer_profiles SET name=label, phone=phone_number
    WHERE user_id=p_trainer_id AND center_id=p_center_id AND deleted_at IS NULL;
  IF NOT FOUND THEN RAISE EXCEPTION '활동 중인 소속 트레이너를 확인해 주세요.' USING ERRCODE='40001'; END IF;
END
$$;

CREATE OR REPLACE FUNCTION public.center_set_trainer_paused(
  p_center_id uuid, p_trainer_id uuid, p_paused boolean
) RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE
  profile public.trainer_profiles%ROWTYPE;
BEGIN
  PERFORM private.require_center_manager(p_center_id);
  -- 관리자 겸직 초대 수락과 동시에 중지되면 관리자와 트레이너의 권한 판정이 갈린다.
  PERFORM 1 FROM auth.users u JOIN public.trainer_profiles t ON t.user_id=u.id
    WHERE u.id=p_trainer_id AND t.center_id=p_center_id FOR UPDATE OF u;
  SELECT * INTO profile FROM public.trainer_profiles
    WHERE user_id=p_trainer_id AND center_id=p_center_id FOR UPDATE;
  IF NOT FOUND OR p_paused IS NULL OR p_trainer_id=auth.uid()
    OR EXISTS (SELECT 1 FROM public.admin_profiles WHERE user_id=p_trainer_id AND deleted_at IS NULL)
    OR EXISTS (SELECT 1 FROM public.member_profiles WHERE user_id=p_trainer_id AND deleted_at IS NULL) THEN
    RAISE EXCEPTION '소속 또는 겸직 권한을 확인해 주세요.' USING ERRCODE='42501';
  END IF;

  IF p_paused AND profile.deleted_at IS NULL THEN
    -- 과거 소속이 섞인 경우에도 다른 센터의 상세 내역을 노출하지 않고 중지를 보류한다.
    IF EXISTS (SELECT 1 FROM private.trainer_workload(p_trainer_id,NULL)
               WHERE active_members>0 OR open_sessions>0) THEN
      RAISE EXCEPTION '유효 계약과 승인 대기·예정 수업을 먼저 정리해 주세요.' USING ERRCODE='P1002';
    END IF;
    INSERT INTO private.center_trainer_pauses(trainer_id,center_id) VALUES(p_trainer_id,p_center_id);
    UPDATE public.trainer_profiles SET deleted_at=now() WHERE user_id=p_trainer_id;
    RETURN;
  ELSIF NOT p_paused THEN
    -- 중지 시각이 일치해야만 복귀한다. 이전 탈퇴자나 별도 처리한 프로필은 건드리지 않는다.
    DELETE FROM private.center_trainer_pauses
      WHERE trainer_id=p_trainer_id AND center_id=p_center_id AND paused_at=profile.deleted_at;
    IF FOUND THEN
      UPDATE public.trainer_profiles SET deleted_at=NULL WHERE user_id=p_trainer_id;
      RETURN;
    END IF;
  END IF;
  RAISE EXCEPTION '활동 상태가 변경됐습니다.' USING ERRCODE='40001';
END
$$;

REVOKE ALL ON FUNCTION public.center_trainers(uuid),public.center_edit_trainer(uuid,uuid,text,text),
  public.center_set_trainer_paused(uuid,uuid,boolean) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.center_trainers(uuid),public.center_edit_trainer(uuid,uuid,text,text),
  public.center_set_trainer_paused(uuid,uuid,boolean) TO authenticated;
-- 이미 로그인한 단말도 다음 데이터 요청부터 업무 접근이 중지된다.
CREATE OR REPLACE FUNCTION public.is_my_trainer_paused() RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $$
  SELECT EXISTS (SELECT 1 FROM private.center_trainer_pauses WHERE trainer_id=auth.uid())
$$;
REVOKE ALL ON FUNCTION public.is_my_trainer_paused() FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.is_my_trainer_paused() TO authenticated;

-- 민감정보 동의 등 권한 위임 함수 내부에서도 동일하게 적용한다.
CREATE OR REPLACE FUNCTION public.is_member_of_trainer(p_member_id uuid) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $$
  SELECT NOT public.is_my_trainer_paused() AND EXISTS (
    SELECT 1 FROM public.pt_contracts
    WHERE member_id=p_member_id AND trainer_id=auth.uid() AND deleted_at IS NULL
  )
$$;

-- 구버전의 본인 ID 전용 정책도 함께 제한한다. 개인 설정·문의는 유지한다.
DO $$
DECLARE
  relation text;
BEGIN
  FOREACH relation IN ARRAY ARRAY[
    'public.member_profiles','public.trainer_profiles','public.pt_contracts','public.sessions',
    'public.session_records','public.member_notes','public.trainer_favorite_exercises',
    'public.trainer_working_hours','public.trainer_days_off','public.messages','public.class_videos',
    'public.class_video_marks','public.body_assessments','public.body_measurements',
    'public.member_conditions','public.condition_coaching_rules','public.outgoing_notifications',
    'public.self_workout_logs','public.ai_call_logs','storage.objects'
  ] LOOP
    -- 별도 브랜치의 휴무일 테이블은 적용된 환경에서만 보호한다.
    IF to_regclass(relation) IS NULL THEN CONTINUE; END IF;
    EXECUTE format('DROP POLICY IF EXISTS trainer_pause_guard ON %s',relation::regclass);
    EXECUTE format('CREATE POLICY trainer_pause_guard ON %s AS RESTRICTIVE TO authenticated
      USING (NOT (SELECT public.is_my_trainer_paused()))
      WITH CHECK (NOT (SELECT public.is_my_trainer_paused()))',relation::regclass);
  END LOOP;
END
$$;

-- 중지 처리와 새 계약·수업이 동시에 실행되면 같은 프로필 행을 잠그고 상태를 다시 확인한다.
CREATE OR REPLACE FUNCTION private.check_trainer_activity() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE
  coach uuid;
  inactive timestamptz;
BEGIN
  IF TG_TABLE_NAME='sessions' THEN
    SELECT trainer_id INTO coach FROM public.pt_contracts WHERE id=NEW.contract_id;
  ELSIF TG_TABLE_NAME='member_profiles' THEN
    -- 회원 코드와 직원 초대를 동시에 수락해도 한 계정에 두 업무가 섞이지 않게 한다.
    IF NEW.user_id IS NOT NULL AND NEW.user_id=auth.uid() THEN
      PERFORM 1 FROM auth.users WHERE id=NEW.user_id FOR UPDATE;
      IF EXISTS (SELECT 1 FROM public.trainer_profiles WHERE user_id=NEW.user_id) THEN
        RAISE EXCEPTION '트레이너 계정은 회원 코드로 연결할 수 없습니다.' USING ERRCODE='42501';
      END IF;
    END IF;
    RETURN NEW;
  ELSE
    coach := NEW.trainer_id;
  END IF;
  SELECT deleted_at INTO inactive FROM public.trainer_profiles WHERE user_id=coach FOR SHARE;
  IF inactive IS NOT NULL THEN
    RAISE EXCEPTION '활동 중인 트레이너를 선택해 주세요.' USING ERRCODE='42501';
  END IF;
  RETURN NEW;
END
$$;
REVOKE ALL ON FUNCTION private.check_trainer_activity() FROM PUBLIC,anon,authenticated;
DROP TRIGGER IF EXISTS trainer_activity ON public.pt_contracts;
CREATE TRIGGER trainer_activity BEFORE INSERT OR UPDATE ON public.pt_contracts
  FOR EACH ROW WHEN (NEW.deleted_at IS NULL) EXECUTE FUNCTION private.check_trainer_activity();
DROP TRIGGER IF EXISTS trainer_activity ON public.sessions;
CREATE TRIGGER trainer_activity BEFORE INSERT OR UPDATE ON public.sessions
  FOR EACH ROW WHEN (NEW.status IN ('scheduled','requested')) EXECUTE FUNCTION private.check_trainer_activity();
DROP TRIGGER IF EXISTS trainer_activity ON public.member_profiles;
CREATE TRIGGER trainer_activity BEFORE INSERT OR UPDATE OF user_id ON public.member_profiles
  FOR EACH ROW EXECUTE FUNCTION private.check_trainer_activity();

CREATE OR REPLACE FUNCTION public.member_booking_availability(p_contract_id uuid, p_day date)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
  parties record;
  candidates integer[];
  available integer[];
BEGIN
  SELECT trainer_id, member_id INTO parties
  FROM public.pt_contracts
  WHERE id = p_contract_id AND member_id = public.current_member_profile_id();
  IF NOT FOUND THEN
    RAISE SQLSTATE 'PT403' USING MESSAGE = '본인 계약으로만 조회할 수 있습니다.';
  END IF;
  IF p_day IS NULL OR NOT isfinite(p_day) THEN
    RAISE SQLSTATE 'PT400' USING MESSAGE = '날짜를 확인해 주세요.';
  END IF;

  -- 근무표를 보존해도 중지 기간에는 신청 가능한 시각이 없다.
  IF EXISTS (SELECT 1 FROM private.center_trainer_pauses WHERE trainer_id=parties.trainer_id) THEN
    RETURN jsonb_build_object('configured',true,'minutes','[]'::jsonb);
  END IF;
  candidates := private.booking_start_minutes(parties.trainer_id, p_day);
  -- 날짜로 예약을 자르면 전날 밤부터 이어지는 수업을 놓칠 수 있다.
  SELECT ARRAY(
    SELECT m FROM unnest(candidates) AS m
    WHERE NOT EXISTS (
      SELECT 1 FROM private.booking_slots b
      WHERE (b.trainer_id = parties.trainer_id OR b.member_id = parties.member_id)
        AND b.occupied_at && tsrange(p_day + make_interval(mins => m),
                                     p_day + make_interval(mins => m + 50), '[)')
    )
    ORDER BY m
  ) INTO available;
  RETURN jsonb_build_object('configured', candidates IS NOT NULL, 'minutes', available);
END;
$$;
REVOKE ALL ON FUNCTION public.member_booking_availability(uuid, date) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.member_booking_availability(uuid, date) TO authenticated;
NOTIFY pgrst, 'reload schema';
COMMIT;
