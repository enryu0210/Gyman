-- 기준은 트레이너별 적용 시작 월로 관리한다. 월별 확정 내역은 이후 변경과 분리한다.
BEGIN;
SET LOCAL lock_timeout='5s';

CREATE TABLE IF NOT EXISTS private.settlement_rates (
  center_id uuid NOT NULL,
  trainer_id uuid NOT NULL,
  starts date NOT NULL,
  bps integer NOT NULL CHECK(bps BETWEEN 0 AND 10000),
  fee integer NOT NULL CHECK(fee>=0),
  changed_by uuid NOT NULL DEFAULT auth.uid(),
  changed_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY(center_id,trainer_id,starts)
);
CREATE TABLE IF NOT EXISTS private.settlement_changes (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  center_id uuid NOT NULL,
  period date NOT NULL,
  kind text NOT NULL,
  source_id uuid NOT NULL,
  previous_trainer uuid,
  next_trainer uuid NOT NULL,
  previous_price bigint,
  next_price bigint,
  actor_id uuid NOT NULL DEFAULT auth.uid(),
  changed_at timestamptz NOT NULL DEFAULT now()
);
CREATE TABLE IF NOT EXISTS private.settlement_closings (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  center_id uuid NOT NULL,
  period date NOT NULL,
  snapshot jsonb NOT NULL,
  closed_by uuid NOT NULL DEFAULT auth.uid(),
  closed_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  reopened_by uuid,
  reopened_at timestamptz
);
CREATE UNIQUE INDEX IF NOT EXISTS one_settlement_per_month
  ON private.settlement_closings(center_id,period) WHERE reopened_at IS NULL;
ALTER TABLE private.settlement_rates ENABLE ROW LEVEL SECURITY;
ALTER TABLE private.settlement_changes ENABLE ROW LEVEL SECURITY;
ALTER TABLE private.settlement_closings ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON private.settlement_rates,private.settlement_changes,private.settlement_closings
  FROM PUBLIC,anon,authenticated;

-- 판매액 합계에 비율을 한 번 적용하고 1원 미만은 버린다. 수업료와 비율은 모두 정수로 저장한다.
CREATE OR REPLACE FUNCTION private.settlement_draft(p_center uuid,p_month date)
RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $$
  WITH items AS MATERIALIZED (
    SELECT a.source_id AS id,a.kind,a.member_id,a.trainer_id,a.price,a.earned_at,
           a.corrected_at IS NOT NULL AS adjusted
    FROM private.settlement_activity a
    WHERE a.center_id=p_center AND a.earned_at>=p_month AND a.earned_at<p_month+interval '1 month'
      AND (a.locked_month IS NULL OR a.locked_month=p_month)
  ), totals AS (
    SELECT trainer_id,coalesce(sum(price),0) AS sales,
      count(*) FILTER(WHERE kind='sale') AS contracts,
      count(*) FILTER(WHERE kind='lesson') AS lessons
    FROM items GROUP BY trainer_id
  ), trainers AS (
    SELECT t.user_id AS id,t.name,t.deleted_at IS NOT NULL AS inactive,
      coalesce(x.sales,0) AS sales,coalesce(x.contracts,0) AS contracts,coalesce(x.lessons,0) AS lessons,
      r.starts,r.fee,r.bps,
      floor(coalesce(x.sales,0)*r.bps/10000)::bigint AS incentive,
      coalesce(x.lessons,0)*r.fee AS teaching
    FROM public.trainer_profiles t LEFT JOIN totals x ON x.trainer_id=t.user_id
    LEFT JOIN LATERAL (
      SELECT starts,fee,bps FROM private.settlement_rates r
      WHERE r.center_id=p_center AND r.trainer_id=t.user_id AND r.starts<=p_month
      ORDER BY starts DESC LIMIT 1
    ) r ON true
    WHERE t.center_id=p_center AND (t.deleted_at IS NULL OR x.trainer_id IS NOT NULL)
  )
  SELECT jsonb_build_object(
    'trainers',coalesce((SELECT jsonb_agg(t ORDER BY t.sales DESC,t.lessons DESC,t.name,t.id) FROM trainers t),'[]'::jsonb),
    'items',coalesce((SELECT jsonb_agg(i ORDER BY i.earned_at DESC,i.kind,i.id) FROM items i),'[]'::jsonb),
    'missing',(SELECT count(*) FROM items WHERE trainer_id IS NULL OR (kind='sale' AND price IS NULL)),
    'need_rates',(SELECT count(*) FROM trainers WHERE bps IS NULL AND contracts+lessons>0),
    'sales',(SELECT coalesce(sum(price),0) FROM items),
    'lessons',(SELECT count(*) FROM items WHERE kind='lesson'),
    'total',(SELECT coalesce(sum(incentive+teaching),0) FROM trainers)
  )
$$;

CREATE OR REPLACE FUNCTION private.require_settlement_manager(p_center uuid,p_month date)
RETURNS void LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $$
BEGIN
  PERFORM private.require_center_manager(p_center);
  IF p_month IS NULL OR NOT isfinite(p_month) OR extract(day FROM p_month)<>1 THEN
    RAISE SQLSTATE 'PT400' USING MESSAGE='정산 월을 확인해 주세요.';
  END IF;
END
$$;

CREATE OR REPLACE FUNCTION public.center_settlement(p_center_id uuid,p_month date)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $$
DECLARE
  closed private.settlement_closings%ROWTYPE;
  draft jsonb;
  report jsonb;
  details jsonb;
BEGIN
  PERFORM private.require_settlement_manager(p_center_id,p_month);
  SELECT * INTO closed FROM private.settlement_closings
    WHERE center_id=p_center_id AND period=p_month AND reopened_at IS NULL;
  draft:=private.settlement_draft(p_center_id,p_month);
  report:=coalesce(closed.snapshot,draft);
  -- 회원 이름은 확정본에 복제하지 않는다. 탈퇴한 회원의 과거 이름을 다시 보여 주지 않는다.
  SELECT coalesce(jsonb_agg((item-'member_id') || jsonb_build_object(
    'member',coalesce(m.name,'이전 회원')) ORDER BY n),'[]'::jsonb) INTO details
    FROM jsonb_array_elements(report->'items') WITH ORDINALITY AS rows(item,n)
    LEFT JOIN public.member_profiles m ON m.id=(item->>'member_id')::uuid
      AND m.center_id=p_center_id AND m.deleted_at IS NULL;
  RETURN report||jsonb_build_object('items',details,
    'revision',coalesce(closed.id::text,md5(draft::text)),
    'closed_at',closed.closed_at,
    'changed',closed.id IS NOT NULL AND (closed.snapshot->'items') IS DISTINCT FROM (draft->'items'));
END
$$;

-- 다른 관리자가 같은 센터의 기준을 바꾸거나 새 수업이 완료된 뒤 과거 화면으로 저장하지 않는다.
CREATE OR REPLACE FUNCTION private.lock_settlement_draft(p_center uuid,p_month date,p_revision text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE
  draft jsonb;
BEGIN
  PERFORM private.require_settlement_manager(p_center,p_month);
  PERFORM pg_advisory_xact_lock(hashtextextended('settlement:'||p_center::text,0));
  IF EXISTS(SELECT 1 FROM private.settlement_closings
    WHERE center_id=p_center AND period=p_month AND reopened_at IS NULL)
  THEN RAISE SQLSTATE 'PT409' USING MESSAGE='이미 확정된 정산입니다. 목록을 다시 확인해 주세요.'; END IF;
  draft:=private.settlement_draft(p_center,p_month);
  IF md5(draft::text) IS DISTINCT FROM p_revision THEN
    RAISE SQLSTATE 'PT409' USING MESSAGE='정산 내역이 변경됐습니다. 새로고침 후 다시 확인해 주세요.';
  END IF;
  RETURN draft;
END
$$;

CREATE OR REPLACE FUNCTION public.set_trainer_rates(
  p_center_id uuid,p_month date,p_revision text,p_trainer_id uuid,p_bps integer,p_fee integer
) RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE
  draft jsonb;
BEGIN
  draft:=private.lock_settlement_draft(p_center_id,p_month,p_revision);
  IF p_bps IS NULL OR p_bps NOT BETWEEN 0 AND 10000 OR p_fee IS NULL OR p_fee<0
    OR NOT EXISTS(SELECT 1 FROM jsonb_array_elements(draft->'trainers') t WHERE t->>'id'=p_trainer_id::text)
  THEN RAISE SQLSTATE 'PT400' USING MESSAGE='트레이너와 인센티브율, 수업료를 확인해 주세요.'; END IF;
  INSERT INTO private.settlement_rates(center_id,trainer_id,starts,bps,fee)
    VALUES(p_center_id,p_trainer_id,p_month,p_bps,p_fee)
    ON CONFLICT(center_id,trainer_id,starts) DO UPDATE
      SET bps=excluded.bps,fee=excluded.fee,changed_by=auth.uid(),changed_at=now();
END
$$;

-- 대강이나 판매자 오기입을 바로잡아도 실제 담당 계약·수업 기록과 원래 기록자는 그대로 둔다.
CREATE OR REPLACE FUNCTION public.correct_settlement_item(
  p_center_id uuid,p_month date,p_revision text,p_kind text,p_id uuid,p_trainer_id uuid,p_price bigint
) RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE
  draft jsonb;
  line jsonb;
BEGIN
  draft:=private.lock_settlement_draft(p_center_id,p_month,p_revision);
  SELECT i INTO line FROM jsonb_array_elements(draft->'items') i
    WHERE i->>'kind'=p_kind AND i->>'id'=p_id::text;
  IF line IS NULL OR NOT EXISTS(SELECT 1 FROM jsonb_array_elements(draft->'trainers') t
    WHERE t->>'id'=p_trainer_id::text)
    OR (p_kind='sale' AND (p_price IS NULL OR p_price NOT BETWEEN 0 AND 2147483647))
    OR (p_kind='lesson' AND p_price IS NOT NULL)
  THEN RAISE SQLSTATE 'PT400' USING MESSAGE='정산 항목과 소속 트레이너, 금액을 확인해 주세요.'; END IF;
  UPDATE private.settlement_sources SET trainer_id=p_trainer_id,corrected_at=now(),
    price_override=CASE WHEN (line->>'price')::bigint IS DISTINCT FROM p_price THEN p_price ELSE price_override END
    WHERE center_id=p_center_id AND kind=p_kind AND source_id=p_id AND locked_month IS NULL;
  IF NOT FOUND THEN RAISE SQLSTATE 'PT409' USING MESSAGE='정산 항목을 다시 확인해 주세요.'; END IF;
  INSERT INTO private.settlement_changes(center_id,period,kind,source_id,previous_trainer,next_trainer,previous_price,next_price)
    VALUES(p_center_id,p_month,p_kind,p_id,(line->>'trainer_id')::uuid,p_trainer_id,(line->>'price')::bigint,p_price);
END
$$;

CREATE OR REPLACE FUNCTION public.set_settlement_closed(
  p_center_id uuid,p_month date,p_revision text,p_closed boolean
) RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE
  draft jsonb;
  locked integer;
BEGIN
  IF p_closed IS TRUE THEN
    draft:=private.lock_settlement_draft(p_center_id,p_month,p_revision);
    IF jsonb_array_length(draft->'items')=0 OR (draft->>'missing')::int>0 OR (draft->>'need_rates')::int>0
    THEN RAISE SQLSTATE 'PT422' USING MESSAGE='실적, 담당자, 금액과 정산 기준을 모두 확인해 주세요.'; END IF;
    UPDATE private.settlement_sources s SET locked_month=p_month
      FROM jsonb_array_elements(draft->'items') item
      WHERE s.center_id=p_center_id AND s.kind=item->>'kind' AND s.source_id=(item->>'id')::uuid
        AND s.locked_month IS NULL;
    GET DIAGNOSTICS locked=ROW_COUNT;
    IF locked<>jsonb_array_length(draft->'items') THEN
      RAISE SQLSTATE 'PT409' USING MESSAGE='다른 정산에 포함된 내역을 확인해 주세요.';
    END IF;
    INSERT INTO private.settlement_closings(center_id,period,snapshot) VALUES(p_center_id,p_month,draft);
  ELSIF p_closed IS FALSE THEN
    PERFORM private.require_settlement_manager(p_center_id,p_month);
    PERFORM pg_advisory_xact_lock(hashtextextended('settlement:'||p_center_id::text,0));
    -- 확정 취소 전의 계산 내역과 처리자를 남겨 재확정하더라도 직전 결과를 대조할 수 있다.
    UPDATE private.settlement_closings SET reopened_at=clock_timestamp(),reopened_by=auth.uid()
      WHERE center_id=p_center_id AND period=p_month AND reopened_at IS NULL AND id::text=p_revision;
    IF NOT FOUND THEN RAISE SQLSTATE 'PT409' USING MESSAGE='확정 상태를 다시 확인해 주세요.'; END IF;
    UPDATE private.settlement_sources SET locked_month=NULL WHERE center_id=p_center_id AND locked_month=p_month;
  ELSE
    RAISE SQLSTATE 'PT400' USING MESSAGE='확정 상태를 확인해 주세요.';
  END IF;
END
$$;

REVOKE ALL ON FUNCTION private.settlement_draft(uuid,date),private.require_settlement_manager(uuid,date),
  private.lock_settlement_draft(uuid,date,text) FROM PUBLIC,anon,authenticated;
REVOKE ALL ON FUNCTION public.center_settlement(uuid,date),public.set_trainer_rates(uuid,date,text,uuid,integer,integer),
  public.correct_settlement_item(uuid,date,text,text,uuid,uuid,bigint),public.set_settlement_closed(uuid,date,text,boolean)
  FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.center_settlement(uuid,date),public.set_trainer_rates(uuid,date,text,uuid,integer,integer),
  public.correct_settlement_item(uuid,date,text,text,uuid,uuid,bigint),public.set_settlement_closed(uuid,date,text,boolean)
  TO authenticated;
NOTIFY pgrst,'reload schema';
COMMIT;
