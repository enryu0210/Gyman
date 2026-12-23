-- 정산에서 사용하는 등록일과 최초 판매 실적을 기준으로 센터 월별 수치를 집계한다.
BEGIN;
SET LOCAL lock_timeout='5s';

-- 오늘의 잔여 횟수를 과거에 적용하면 다음 달에 끝난 계약까지 이탈로 잡힌다.
-- 그 달까지의 차감만 세고, 마지막 회차가 소진된 날과 만료일 중 이른 날을 사용한다.
CREATE OR REPLACE FUNCTION private.monthly_member_counts(p_center uuid,p_month date,p_through date)
RETURNS jsonb LANGUAGE sql STABLE SET search_path='' AS $$
  WITH contracts AS MATERIALIZED (
    SELECT a.source_id,a.member_id,a.earned_at,c.end_date,c.total_sessions
    FROM private.settlement_activity a JOIN public.pt_contracts c ON c.id=a.source_id
    WHERE a.center_id=p_center AND a.kind='sale' AND a.earned_at<p_through+1
  ), deducted AS (
    SELECT s.contract_id,(s.scheduled_at AT TIME ZONE 'UTC')::date AS day,
      row_number() OVER(PARTITION BY s.contract_id ORDER BY s.scheduled_at,s.id) AS number
    FROM public.sessions s JOIN contracts c ON c.source_id=s.contract_id
    WHERE s.status IN ('done','no_show','late_cancel')
      AND s.scheduled_at<((p_through+1)::timestamp AT TIME ZONE 'UTC')
  ), timeline AS (
    SELECT c.member_id,c.earned_at,c.earned_at::date AS bought,
      least(c.end_date,d.day) AS finished,
      max(c.earned_at) OVER(PARTITION BY c.member_id) AS last_sale
    FROM contracts c LEFT JOIN deducted d ON d.contract_id=c.source_id AND d.number=c.total_sessions
  ), people AS (
    -- 선등록은 실제 시작일 전에도 계약을 보유하므로 공백 기간에 이탈로 분류하지 않는다.
    SELECT member_id,min(bought)>=p_month AS first_time,max(bought)>=p_month AS registered,
      bool_or(bought<p_month AND (finished IS NULL OR finished>=p_month)) AS opening,
      bool_or(finished IS NULL OR finished>p_through) AS retained,
      bool_or(finished BETWEEN p_month AND p_through) AS ending,
      bool_or(finished BETWEEN p_month AND p_through AND last_sale>earned_at) AS renewed
    FROM timeline GROUP BY member_id
  )
  SELECT jsonb_build_object(
    'registered',count(*) FILTER(WHERE registered),'new',count(*) FILTER(WHERE first_time),
    'ending',count(*) FILTER(WHERE ending),'renewed',count(*) FILTER(WHERE renewed),
    'opening',count(*) FILTER(WHERE opening),'lost',count(*) FILTER(WHERE opening AND NOT retained),
    'remaining',count(*) FILTER(WHERE retained)
  ) FROM people
$$;

-- 매출 추이에 6개월치 정산 상세를 매번 생성하지 않는다. 미확정분만 한 번에 집계한다.
CREATE OR REPLACE FUNCTION private.monthly_sales_trend(p_center uuid,p_month date)
RETURNS jsonb LANGUAGE sql STABLE SET search_path='' AS $$
  WITH sales AS (
    SELECT date_trunc('month',a.earned_at)::date AS month,sum(a.price) AS amount,
      count(*) FILTER(WHERE a.price IS NULL) AS missing
    FROM private.settlement_activity a
    WHERE a.center_id=p_center AND a.kind='sale'
      AND a.earned_at>=p_month-interval '5 months' AND a.earned_at<p_month+interval '1 month'
    GROUP BY 1
  )
  SELECT jsonb_agg(jsonb_build_object(
    'month',m::date,'closed',c.id IS NOT NULL,
    'sales',coalesce((c.snapshot->>'sales')::bigint,s.amount,0),
    'unknown',CASE WHEN c.id IS NOT NULL THEN 0 ELSE coalesce(s.missing,0) END
  ) ORDER BY m)
  FROM generate_series(p_month-interval '5 months',p_month::timestamp,interval '1 month') m
  LEFT JOIN private.settlement_closings c ON c.center_id=p_center AND c.period=m::date AND c.reopened_at IS NULL
  LEFT JOIN sales s ON s.month=m::date
$$;

CREATE OR REPLACE FUNCTION public.center_monthly_report(p_center_id uuid,p_month date)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $$
DECLARE
  today date:=(now() AT TIME ZONE 'Asia/Seoul')::date;
  through_day date;
  closing private.settlement_closings%ROWTYPE;
  draft jsonb;
  report jsonb;
  rows_by_trainer jsonb;
BEGIN
  PERFORM private.require_settlement_manager(p_center_id,p_month);
  IF p_month>today THEN RAISE SQLSTATE 'PT400' USING MESSAGE='이번 달까지 조회할 수 있습니다.'; END IF;
  through_day:=least(today,(p_month+interval '1 month')::date-1);
  SELECT * INTO closing FROM private.settlement_closings
    WHERE center_id=p_center_id AND period=p_month AND reopened_at IS NULL;
  draft:=private.settlement_draft(p_center_id,p_month);
  report:=coalesce(closing.snapshot,draft);

  -- 누락이 있는 트레이너의 비용을 0원으로 오인하지 않도록 구분한다.
  -- 회원 식별자나 건별 가격은 반환하지 않는다. 담당 미지정 건도 합계 대조를 위해 별도로 표시한다.
  WITH items AS (
    SELECT i->>'trainer_id' AS trainer,
      count(*) FILTER(WHERE i->>'kind'='sale') AS contracts,
      count(*) FILTER(WHERE i->>'kind'='lesson') AS lessons,
      coalesce(sum((i->>'price')::bigint),0) AS sales,
      count(*) FILTER(WHERE i->>'kind'='sale' AND i->>'price' IS NULL) AS unknown
    FROM jsonb_array_elements(report->'items') i GROUP BY 1
  )
  SELECT coalesce(jsonb_agg(jsonb_build_object(
    'name',coalesce(t->>'name','담당 미지정'),'assigned',x.trainer IS NOT NULL,
    'contracts',x.contracts,'lessons',x.lessons,'sales',x.sales,'unknown',x.unknown,
    'incentive',CASE WHEN x.unknown=0 THEN t->'incentive' END,'teaching',t->'teaching'
  ) ORDER BY x.sales DESC,x.lessons DESC,t->>'name',x.trainer),'[]'::jsonb) INTO rows_by_trainer
  FROM items x LEFT JOIN jsonb_array_elements(report->'trainers') t ON t->>'id'=x.trainer;

  RETURN jsonb_build_object(
    'center',(SELECT name FROM public.centers WHERE id=p_center_id),
    'month',p_month,'through',through_day,'current',p_month=date_trunc('month',today)::date,
    'closed_at',closing.closed_at,
    'changed',closing.id IS NOT NULL AND (closing.snapshot->'items') IS DISTINCT FROM (draft->'items'),
    'missing',report->'missing','need_rates',report->'need_rates',
    'trend',private.monthly_sales_trend(p_center_id,p_month),
    'members',private.monthly_member_counts(p_center_id,p_month,through_day),
    'trainers',rows_by_trainer
  );
END
$$;
REVOKE ALL ON FUNCTION private.monthly_member_counts(uuid,date,date),private.monthly_sales_trend(uuid,date),
  public.center_monthly_report(uuid,date) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.center_monthly_report(uuid,date) TO authenticated;
NOTIFY pgrst,'reload schema';
COMMIT;
