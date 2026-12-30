-- 셀프 기록의 기존 회원·담당자 권한과 날짜 수정, 삭제 수명주기를 그대로 따른다.
BEGIN;
SET LOCAL lock_timeout='5s';
ALTER TABLE public.self_workout_logs ADD COLUMN set_results jsonb;

-- 브라우저가 전달하는 값 중 수치와 종목만 허용한다. 동영상·사진·링크는 저장하지 않는다.
CREATE FUNCTION private.validate_workout_sets() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE
  item jsonb;
  field text;
BEGIN
  IF NEW.set_results IS NULL THEN RETURN NEW; END IF;
  IF public.current_member_profile_id() IS DISTINCT FROM NEW.member_id
     OR NOT private.health_record_allowed(NEW.member_id,false) THEN
    RAISE EXCEPTION '회원 본인의 건강정보 기록 동의가 필요합니다.' USING ERRCODE='42501';
  END IF;
  IF jsonb_typeof(NEW.set_results) <> 'array' OR jsonb_array_length(NEW.set_results) NOT BETWEEN 1 AND 100
     OR pg_column_size(NEW.set_results)>65536 THEN
    RAISE EXCEPTION '세트 목록을 확인하세요.';
  END IF;
  FOR item IN SELECT value FROM jsonb_array_elements(NEW.set_results) LOOP
    IF jsonb_typeof(item)<>'object' OR
       NOT (item ?& ARRAY['exercise','events','measured','flags','manual','center']) OR
       item - ARRAY['exercise','events','measured','flags','manual','center'] <> '{}'::jsonb OR
       coalesce(item->>'exercise','') NOT IN ('front','side','lunge','deadlift','bench') THEN
      RAISE EXCEPTION '지원하지 않는 세트입니다.';
    END IF;
    FOREACH field IN ARRAY ARRAY['events','measured','flags','manual'] LOOP
      IF jsonb_typeof(item->field)<>'number' OR (item->>field) !~ '^[0-9]{1,4}$' THEN
        RAISE EXCEPTION '분석 건수가 올바르지 않습니다.';
      END IF;
    END LOOP;
    IF (item->>'measured')::int > (item->>'events')::int OR
       ((item->>'measured')::int=0) IS DISTINCT FROM (item->'center'='null'::jsonb) OR
       (item->'center'<>'null'::jsonb AND
        (jsonb_typeof(item->'center')<>'number' OR
         (item->>'center')::numeric NOT BETWEEN -500 AND 500 OR
         (item->>'exercise' NOT IN ('front','side') AND (item->>'center')::numeric NOT BETWEEN 0 AND 180))) THEN
      RAISE EXCEPTION '측정값을 확인하세요.';
    END IF;
  END LOOP;
  RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION private.validate_workout_sets() FROM PUBLIC,anon,authenticated;
CREATE TRIGGER validate_workout_sets BEFORE INSERT OR UPDATE OF set_results,member_id
ON public.self_workout_logs FOR EACH ROW EXECUTE FUNCTION private.validate_workout_sets();

-- 같은 분석 탭의 재시도는 기존 일지의 세트만 갱신한다. 본인이 쓴 메모와 날짜는 유지한다.
CREATE FUNCTION public.save_workout_sets(p_account uuid,p_id uuid,p_date date,p_sets jsonb)
RETURNS uuid LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $$
DECLARE result uuid;
BEGIN
  IF auth.uid() IS NULL OR auth.uid() IS DISTINCT FROM p_account OR p_sets IS NULL
     OR public.current_user_role() IS DISTINCT FROM 'member' THEN
    RAISE EXCEPTION '회원 계정을 확인하세요.' USING ERRCODE='42501';
  END IF;
  INSERT INTO public.self_workout_logs AS logs(id,logged_at,workout,set_results)
    VALUES(p_id,p_date,'세트 영상 분석',p_sets)
    ON CONFLICT(id) DO UPDATE SET set_results=excluded.set_results
    WHERE logs.member_id=public.current_member_profile_id() AND logs.set_results IS NOT NULL
    RETURNING id INTO result;
  IF result IS NULL THEN RAISE EXCEPTION '다른 기록을 변경할 수 없습니다.'; END IF;
  RETURN result;
END;
$$;
REVOKE ALL ON FUNCTION public.save_workout_sets(uuid,uuid,date,jsonb) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.save_workout_sets(uuid,uuid,date,jsonb) TO authenticated;
COMMIT;
