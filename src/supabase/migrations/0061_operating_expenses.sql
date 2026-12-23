-- 계약 매출과 정산의 원본은 건드리지 않고, 센터 관리자가 입력한 운영비를 월별로 관리한다.
BEGIN;
SET LOCAL lock_timeout='5s';

-- 운영비가 0원임을 확인한 달과 아직 입력하지 않은 달을 구분한다.
CREATE TABLE IF NOT EXISTS private.operating_months (
  center_id uuid NOT NULL REFERENCES public.centers(id),
  period date NOT NULL CHECK (isfinite(period) AND extract(day FROM period)=1),
  confirmed_zero boolean NOT NULL,
  revision uuid NOT NULL DEFAULT gen_random_uuid(),
  changed_by uuid NOT NULL DEFAULT auth.uid(),
  changed_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  PRIMARY KEY (center_id,period)
);

CREATE TABLE IF NOT EXISTS private.operating_expenses (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  center_id uuid NOT NULL REFERENCES public.centers(id),
  period date NOT NULL CHECK (isfinite(period) AND extract(day FROM period)=1),
  category text NOT NULL CHECK (category IN ('salary','rent','utilities','marketing','equipment','maintenance','other')),
  title text NOT NULL CHECK (char_length(title) BETWEEN 1 AND 80),
  fixed boolean NOT NULL,
  amount integer NOT NULL CHECK (amount>0),
  trainer_id uuid,
  copied_from uuid REFERENCES private.operating_expenses(id),
  replaces uuid REFERENCES private.operating_expenses(id),
  created_by uuid NOT NULL DEFAULT auth.uid(),
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  voided_by uuid,
  voided_at timestamptz,
  CHECK ((category='salary')=(trainer_id IS NOT NULL) AND (category<>'salary' OR fixed)),
  CHECK ((voided_at IS NULL)=(voided_by IS NULL))
);
CREATE INDEX IF NOT EXISTS operating_expenses_period ON private.operating_expenses(center_id,period)
  WHERE voided_at IS NULL;
CREATE UNIQUE INDEX IF NOT EXISTS operating_salary_once ON private.operating_expenses(center_id,period,trainer_id)
  WHERE voided_at IS NULL AND category='salary';
ALTER TABLE private.operating_months ENABLE ROW LEVEL SECURITY;
ALTER TABLE private.operating_expenses ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON private.operating_months,private.operating_expenses FROM PUBLIC,anon,authenticated;

-- 복사 후보는 서버가 정한다. 이번 달에 이미 입력했거나 중지한 트레이너의 급여는 가져오지 않는다.
CREATE OR REPLACE FUNCTION private.expense_book(p_center uuid,p_month date)
RETURNS jsonb LANGUAGE sql STABLE SET search_path='' AS $$
  WITH roster AS (
    SELECT t.user_id AS id,t.name,t.deleted_at IS NOT NULL AS paused
    FROM public.trainer_profiles t
    LEFT JOIN private.center_trainer_pauses p ON p.trainer_id=t.user_id AND p.center_id=t.center_id
      AND p.paused_at=t.deleted_at
    WHERE t.center_id=p_center AND (t.deleted_at IS NULL OR p.trainer_id IS NOT NULL)
  ), entries AS (
    SELECT id,period,category,title,fixed,amount,trainer_id,copied_from
    FROM private.operating_expenses
    WHERE center_id=p_center AND voided_at IS NULL
      AND (period=p_month OR (fixed AND period=(p_month-interval '1 month')::date))
  ), current_rows AS (
    SELECT * FROM entries WHERE period=p_month
  ), candidates AS (
    SELECT e.* FROM entries e WHERE e.period<p_month
      AND (e.trainer_id IS NULL OR EXISTS (SELECT 1 FROM roster t WHERE t.id=e.trainer_id AND NOT t.paused))
      AND NOT EXISTS (
        SELECT 1 FROM current_rows c WHERE c.copied_from=e.id
          OR (c.category=e.category AND (c.trainer_id=e.trainer_id OR (e.trainer_id IS NULL AND lower(c.title)=lower(e.title))))
      )
  ), data AS (
    SELECT jsonb_build_object(
      'zero',coalesce(m.confirmed_zero,false),
      'version',m.revision,
      'entries',coalesce((SELECT jsonb_agg(c ORDER BY c.fixed DESC,c.category,c.title,c.id) FROM current_rows c),'[]'::jsonb),
      'copyable',coalesce((SELECT jsonb_agg(e ORDER BY e.category,e.title,e.id) FROM candidates e),'[]'::jsonb),
      'staff',coalesce((SELECT jsonb_agg(t ORDER BY t.paused,t.name,t.id) FROM roster t),'[]'::jsonb)
    ) AS book
    FROM (VALUES(1)) AS seed(n)
    LEFT JOIN private.operating_months m ON m.center_id=p_center AND m.period=p_month
  )
  -- 전월 금액이나 명단이 바뀌면 열어 둔 복사 확인 창에서도 다시 검토한다.
  SELECT (book-'version')||jsonb_build_object('revision',md5(p_center::text||p_month::text||book::text)) FROM data
$$;

-- 기존 리포트와 같은 시점의 정산·운영비를 한 요청으로 읽는다.
CREATE OR REPLACE FUNCTION public.center_operating_report(p_center_id uuid,p_month date)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $$
DECLARE
  report jsonb;
BEGIN
  report:=public.center_monthly_report(p_center_id,p_month);
  RETURN report||jsonb_build_object('expenses',private.expense_book(p_center_id,p_month));
END
$$;

CREATE OR REPLACE FUNCTION public.manage_operating_expenses(
  p_center_id uuid,p_month date,p_revision text,p_action text,
  p_id uuid DEFAULT NULL,p_category text DEFAULT NULL,p_title text DEFAULT NULL,
  p_fixed boolean DEFAULT NULL,p_amount integer DEFAULT NULL,p_trainer_id uuid DEFAULT NULL
) RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE
  book jsonb;
  entry_title text:=regexp_replace(p_title,'^[[:space:]]+|[[:space:]]+$','','g');
  previous private.operating_expenses%ROWTYPE;
BEGIN
  PERFORM private.require_settlement_manager(p_center_id,p_month);
  IF p_month>(now() AT TIME ZONE 'Asia/Seoul')::date OR p_action IS NULL
    OR p_action NOT IN ('create','edit','delete','copy','zero','reset')
    OR (p_action IN ('edit','delete'))<>(p_id IS NOT NULL)
  THEN RAISE SQLSTATE 'PT400' USING MESSAGE='운영비 작업과 대상 월을 확인해 주세요.'; END IF;

  -- 서로 다른 달의 변경도 동시에 전월 복사에 영향을 주므로 센터별로 순서를 보장한다.
  PERFORM pg_advisory_xact_lock(hashtextextended('expenses:'||p_center_id::text,0));
  book:=private.expense_book(p_center_id,p_month);
  IF book->>'revision' IS DISTINCT FROM p_revision THEN
    RAISE SQLSTATE 'PT409' USING MESSAGE='운영비가 변경됐습니다. 최신 내역을 확인해 주세요.';
  END IF;
  IF p_id IS NOT NULL THEN
    -- 원본은 취소 이력으로 남긴다. 뒤의 검증이나 저장이 실패하면 이 변경도 함께 취소된다.
    UPDATE private.operating_expenses SET voided_at=clock_timestamp(),voided_by=auth.uid()
      WHERE center_id=p_center_id AND period=p_month AND id=p_id AND voided_at IS NULL
      RETURNING * INTO previous;
    IF NOT FOUND THEN RAISE SQLSTATE 'PT409' USING MESSAGE='운영비 항목을 다시 확인해 주세요.'; END IF;
  END IF;

  IF p_action IN ('create','edit') THEN
    IF p_category='salary' THEN
      SELECT t->>'name' INTO entry_title FROM jsonb_array_elements(book->'staff') t WHERE t->>'id'=p_trainer_id::text;
      IF entry_title IS NULL OR p_fixed IS NOT TRUE THEN
        RAISE SQLSTATE 'PT400' USING MESSAGE='기본급은 소속 트레이너의 고정비로 입력해 주세요.';
      END IF;
    ELSIF p_trainer_id IS NOT NULL THEN
      RAISE SQLSTATE 'PT400' USING MESSAGE='기본급에만 트레이너를 지정할 수 있습니다.';
    END IF;
    IF p_category IS NULL OR p_category NOT IN ('salary','rent','utilities','marketing','equipment','maintenance','other')
      OR p_amount IS NULL OR p_amount<=0 OR p_fixed IS NULL OR entry_title IS NULL
      OR char_length(entry_title) NOT BETWEEN 1 AND 80 OR entry_title ~ '[[:cntrl:]]'
    THEN RAISE SQLSTATE 'PT400' USING MESSAGE='분류, 항목 이름과 양의 정수 금액을 확인해 주세요.'; END IF;
    INSERT INTO private.operating_expenses(center_id,period,category,title,fixed,amount,trainer_id,copied_from,replaces)
      VALUES(p_center_id,p_month,p_category,entry_title,p_fixed,p_amount,p_trainer_id,previous.copied_from,p_id);
  ELSIF p_action='copy' THEN
    INSERT INTO private.operating_expenses(center_id,period,category,title,fixed,amount,trainer_id,copied_from)
      SELECT p_center_id,p_month,e.category,e.title,true,e.amount,e.trainer_id,e.id
      FROM private.operating_expenses e JOIN jsonb_array_elements(book->'copyable') candidate
        ON e.id=(candidate->>'id')::uuid
      WHERE e.center_id=p_center_id AND e.fixed AND e.voided_at IS NULL;
    IF NOT FOUND THEN RAISE SQLSTATE 'PT409' USING MESSAGE='가져올 전월 고정비가 없습니다.'; END IF;
  ELSIF p_action IN ('zero','reset') AND (jsonb_array_length(book->'entries')>0
      OR (book->>'zero')::boolean=(p_action='zero')) THEN
    RAISE SQLSTATE 'PT409' USING MESSAGE='운영비가 비어 있을 때만 0원 확인 상태를 변경할 수 있습니다.';
  END IF;
  INSERT INTO private.operating_months(center_id,period,confirmed_zero)
    VALUES(p_center_id,p_month,p_action='zero')
    ON CONFLICT(center_id,period) DO UPDATE SET confirmed_zero=excluded.confirmed_zero,
      revision=excluded.revision,changed_by=excluded.changed_by,changed_at=excluded.changed_at;
EXCEPTION WHEN unique_violation THEN
  RAISE SQLSTATE 'PT409' USING MESSAGE='이달 기본급이 이미 등록된 트레이너입니다. 기존 항목을 수정해 주세요.';
END
$$;

REVOKE ALL ON FUNCTION private.expense_book(uuid,date),public.center_operating_report(uuid,date),
  public.manage_operating_expenses(uuid,date,text,text,uuid,text,text,boolean,integer,uuid)
  FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.center_operating_report(uuid,date),
  public.manage_operating_expenses(uuid,date,text,text,uuid,text,text,boolean,integer,uuid) TO authenticated;
NOTIFY pgrst,'reload schema';
COMMIT;
