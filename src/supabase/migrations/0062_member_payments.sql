-- 계약 판매 실적과 별개로 확인된 청구액과 실제 입출금만 기록한다.
BEGIN;
SET LOCAL lock_timeout='5s';

-- 수납 확인 전에는 청구 정보가 없다. 기존 고객을 일괄 미납 처리하지 않기 위해서다.
CREATE TABLE IF NOT EXISTS private.payment_accounts (
  contract_id uuid PRIMARY KEY,
  center_id uuid NOT NULL,
  member_id uuid NOT NULL,
  base integer NOT NULL CHECK (base >= 0),
  due_on date,
  closed boolean NOT NULL DEFAULT false,
  revision uuid NOT NULL,
  changed_by uuid NOT NULL,
  changed_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE(center_id,contract_id)
);
CREATE INDEX IF NOT EXISTS payment_member ON private.payment_accounts(center_id,member_id);

-- 결제 전 청구액·예정일만 정정한 경우도 누가 어떤 기준을 적용했는지 복원할 수 있어야 한다.
CREATE TABLE IF NOT EXISTS private.payment_changes (
  revision uuid PRIMARY KEY,
  center_id uuid NOT NULL,
  contract_id uuid NOT NULL,
  action text NOT NULL CHECK (action IN ('plan','pay','refund','full','void')),
  base integer NOT NULL,
  due_on date,
  closed boolean NOT NULL,
  changed_by uuid NOT NULL,
  changed_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  FOREIGN KEY (center_id,contract_id) REFERENCES private.payment_accounts(center_id,contract_id)
);
CREATE INDEX IF NOT EXISTS payment_changes_contract ON private.payment_changes(center_id,contract_id,changed_at);

-- 전체 환불은 원결제 수단마다 한 행을 남기되 한 번에 되돌릴 수 있도록 묶는다.
CREATE TABLE IF NOT EXISTS private.payment_entries (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  center_id uuid NOT NULL,
  contract_id uuid NOT NULL,
  batch uuid NOT NULL REFERENCES private.payment_changes(revision),
  kind text NOT NULL CHECK (kind IN ('pay','refund','full')),
  method text NOT NULL CHECK (method IN ('card','cash','transfer')),
  amount integer NOT NULL CHECK (amount>0),
  occurred_on date NOT NULL,
  receipt_id uuid REFERENCES private.payment_entries(id),
  created_by uuid NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  voided_by uuid,
  voided_at timestamptz,
  FOREIGN KEY (center_id,contract_id) REFERENCES private.payment_accounts(center_id,contract_id),
  CHECK ((kind='pay')=(receipt_id IS NULL)),
  CHECK ((voided_at IS NULL)=(voided_by IS NULL))
);
CREATE INDEX IF NOT EXISTS payment_history ON private.payment_entries(center_id,contract_id);
CREATE INDEX IF NOT EXISTS payment_period ON private.payment_entries(center_id,occurred_on) WHERE voided_at IS NULL;
CREATE INDEX IF NOT EXISTS payment_receipt ON private.payment_entries(receipt_id) WHERE receipt_id IS NOT NULL;
ALTER TABLE private.payment_accounts ENABLE ROW LEVEL SECURITY;
ALTER TABLE private.payment_entries ENABLE ROW LEVEL SECURITY;
ALTER TABLE private.payment_changes ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON private.payment_accounts,private.payment_entries,private.payment_changes FROM PUBLIC,anon,authenticated;

-- 인수인계 뒤에도 최초 센터·회원·계약 조합을 확인한다. 보관 이력에는 현재 개인정보를 붙이지 않는다.
CREATE OR REPLACE VIEW private.payment_contracts WITH (security_invoker=true) AS
SELECT x.center_id,x.member_id,x.contract_id,m.name,c.total_sessions,c.start_date,
       CASE WHEN c.price>=0 THEN c.price END AS price
FROM private.settlement_sources x
JOIN public.pt_contracts c ON c.id=x.contract_id AND c.member_id=x.member_id AND c.deleted_at IS NULL
JOIN public.member_profiles m ON m.id=x.member_id AND m.center_id=x.center_id AND m.deleted_at IS NULL
WHERE x.kind='sale' AND (c.center_id IS NULL OR c.center_id=x.center_id);

CREATE OR REPLACE VIEW private.refundable_receipts WITH (security_invoker=true) AS
SELECT e.id,e.center_id,e.contract_id,e.method,e.occurred_on,e.amount-coalesce((
  SELECT sum(f.amount) FROM private.payment_entries f WHERE f.receipt_id=e.id AND f.voided_at IS NULL
),0) AS available
FROM private.payment_entries e WHERE e.kind='pay' AND e.voided_at IS NULL;
REVOKE ALL ON private.payment_contracts,private.refundable_receipts FROM PUBLIC,anon,authenticated;

-- 목록은 회원별로 합칠 계약 요약만 전달하고 해당 회원을 연 경우에만 원장을 읽는다.
CREATE OR REPLACE FUNCTION public.member_payment_book(p_center_id uuid,p_member_id uuid DEFAULT NULL)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $$
DECLARE
  items jsonb;
BEGIN
  PERFORM private.require_center_manager(p_center_id);
  WITH contracts AS (
    SELECT c.*,false AS archived FROM private.payment_contracts c WHERE c.center_id=p_center_id
    UNION ALL
    SELECT a.center_id,a.member_id,a.contract_id,'보관 회원',NULL,NULL,NULL,true
    FROM private.payment_accounts a WHERE a.center_id=p_center_id AND NOT EXISTS (
      SELECT 1 FROM private.payment_contracts c WHERE c.center_id=a.center_id AND c.contract_id=a.contract_id
    )
  )
  SELECT coalesce(jsonb_agg(jsonb_build_object(
    'member',c.member_id,'name',c.name,'id',c.contract_id,'sessions',c.total_sessions,
    'start',c.start_date,'price',c.price,'archived',c.archived,
    'revision',coalesce(a.revision::text,'initial:'||coalesce(c.price::text,'?')),
    'base',a.base,'due',a.due_on,'closed',coalesce(a.closed,false),
    'paid',coalesce(t.paid,0),'refunded',coalesce(t.refunded,0),
    'entries',CASE WHEN p_member_id IS NOT NULL THEN (
      SELECT coalesce(jsonb_agg(jsonb_build_object(
        'id',e.id,'kind',e.kind,'method',e.method,'amount',e.amount,'date',e.occurred_on,
        'receipt',e.receipt_id,'voided',e.voided_at IS NOT NULL
      ) ORDER BY e.occurred_on DESC,e.created_at DESC,e.id),'[]')
      FROM private.payment_entries e WHERE e.center_id=c.center_id AND e.contract_id=c.contract_id
    ) END
  ) ORDER BY c.archived,c.start_date DESC,c.contract_id),'[]') INTO items
  FROM contracts c
  LEFT JOIN private.payment_accounts a ON a.center_id=c.center_id AND a.contract_id=c.contract_id
  LEFT JOIN LATERAL (
    SELECT sum(e.amount) FILTER (WHERE e.kind='pay') AS paid,
           sum(e.amount) FILTER (WHERE e.kind<>'pay') AS refunded
    FROM private.payment_entries e
    WHERE e.center_id=c.center_id AND e.contract_id=c.contract_id AND e.voided_at IS NULL
  ) t ON true
  WHERE p_member_id IS NULL OR c.member_id=p_member_id;
  RETURN jsonb_build_object('today',(now() AT TIME ZONE 'Asia/Seoul')::date,'contracts',items);
END
$$;

CREATE OR REPLACE FUNCTION public.manage_member_payment(
  p_center_id uuid,p_contract_id uuid,p_revision text,p_action text,
  p_amount integer DEFAULT NULL,p_method text DEFAULT NULL,p_date date DEFAULT NULL,
  p_due date DEFAULT NULL,p_entry_id uuid DEFAULT NULL
) RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE
  source private.payment_contracts%ROWTYPE;
  account private.payment_accounts%ROWTYPE;
  entry private.payment_entries%ROWTYPE;
  paid bigint;
  refunded bigint;
  version uuid:=gen_random_uuid();
  actor uuid:=auth.uid();
  today date:=(now() AT TIME ZONE 'Asia/Seoul')::date;
BEGIN
  PERFORM private.require_center_manager(p_center_id);
  -- 첫 결제 시에도 동일한 계약을 잠근 뒤 버전을 다시 읽어 두 기기의 중복 저장을 차단한다.
  SELECT * INTO source FROM private.payment_contracts
    WHERE center_id=p_center_id AND contract_id=p_contract_id FOR UPDATE;
  IF NOT FOUND THEN RAISE SQLSTATE 'PT409' USING MESSAGE='계약을 다시 확인해 주세요.'; END IF;
  SELECT * INTO account FROM private.payment_accounts
    WHERE center_id=p_center_id AND contract_id=p_contract_id FOR UPDATE;
  IF p_revision IS DISTINCT FROM coalesce(account.revision::text,'initial:'||coalesce(source.price::text,'?')) THEN
    RAISE SQLSTATE 'PT409' USING MESSAGE='다른 변경이 있습니다. 최신 내역을 확인해 주세요.';
  END IF;
  SELECT coalesce(sum(amount) FILTER (WHERE kind='pay'),0),
         coalesce(sum(amount) FILTER (WHERE kind<>'pay'),0) INTO paid,refunded
    FROM private.payment_entries WHERE center_id=p_center_id AND contract_id=p_contract_id AND voided_at IS NULL;
  IF p_action IS NULL OR p_action NOT IN ('plan','pay','refund','full','void')
    OR (account.closed AND p_action<>'void')
    OR (p_action IN ('pay','refund','full') AND
        (p_date IS NULL OR p_date NOT BETWEEN date '0001-01-01' AND today))
    OR (p_action IN ('pay','refund') AND (p_amount IS NULL OR p_amount<=0))
    OR (p_due IS NOT NULL AND (p_action NOT IN ('pay','plan') OR p_due NOT BETWEEN date '0001-01-01' AND date '9999-12-31'))
  THEN RAISE SQLSTATE 'PT400' USING MESSAGE='처리 종류, 금액과 날짜를 확인해 주세요.'; END IF;

  account.base:=coalesce(account.base,source.price);
  IF p_action='plan' THEN
    IF p_amount IS NULL OR p_amount<paid THEN
      RAISE SQLSTATE 'PT400' USING MESSAGE='청구 기준액은 누적 결제액 이상이어야 합니다.';
    END IF;
    account.base:=p_amount;
    account.due_on:=p_due;
  ELSIF p_action='pay' THEN
    IF account.base IS NULL OR p_amount>account.base-paid OR p_method IS NULL
       OR p_method NOT IN ('card','cash','transfer') THEN
      RAISE SQLSTATE 'PT400' USING MESSAGE='미수 잔액과 결제수단을 확인해 주세요.';
    END IF;
    paid:=paid+p_amount;
    account.due_on:=p_due;
  ELSIF p_action='refund' THEN
    SELECT * INTO entry FROM private.payment_entries
      WHERE center_id=p_center_id AND contract_id=p_contract_id AND id=p_entry_id
        AND kind='pay' AND voided_at IS NULL;
    IF NOT FOUND OR p_date<entry.occurred_on
       OR p_amount>(SELECT available FROM private.refundable_receipts WHERE id=p_entry_id)
    THEN RAISE SQLSTATE 'PT400' USING MESSAGE='원결제, 환불 가능액과 환불일을 확인해 주세요.'; END IF;
  ELSIF p_action='full' THEN
    IF paid<=refunded OR EXISTS (SELECT 1 FROM private.payment_entries
        WHERE center_id=p_center_id AND contract_id=p_contract_id AND voided_at IS NULL AND occurred_on>p_date)
    THEN RAISE SQLSTATE 'PT400' USING MESSAGE='남은 수납액과 마지막 거래일을 확인해 주세요.'; END IF;
    account.closed:=true;
  ELSE
    SELECT * INTO entry FROM private.payment_entries
      WHERE center_id=p_center_id AND contract_id=p_contract_id AND id=p_entry_id AND voided_at IS NULL;
    IF NOT FOUND OR (account.closed AND entry.kind<>'full') OR EXISTS (
       SELECT 1 FROM private.payment_entries WHERE receipt_id=entry.id AND voided_at IS NULL
    ) THEN RAISE SQLSTATE 'PT409' USING MESSAGE='연결된 환불 기록부터 취소해 주세요.'; END IF;
    -- 오입력 취소는 실제 출금이 아니다. 최초 거래일의 합계에서 제외하고 감사 이력은 남긴다.
    UPDATE private.payment_entries SET voided_at=now(),voided_by=actor
      WHERE center_id=p_center_id AND contract_id=p_contract_id AND batch=entry.batch;
    IF entry.kind='pay' THEN paid:=paid-entry.amount; END IF;
    account.closed:=false;
  END IF;
  IF account.closed OR paid=account.base THEN account.due_on:=NULL; END IF;

  INSERT INTO private.payment_accounts(center_id,contract_id,member_id,base,due_on,closed,revision,changed_by)
    VALUES(p_center_id,p_contract_id,source.member_id,account.base,account.due_on,coalesce(account.closed,false),version,actor)
  ON CONFLICT (contract_id) DO UPDATE SET base=excluded.base,due_on=excluded.due_on,closed=excluded.closed,
    revision=excluded.revision,changed_by=actor,changed_at=now()
    WHERE payment_accounts.center_id=p_center_id AND payment_accounts.member_id=source.member_id;
  IF NOT FOUND THEN RAISE SQLSTATE 'PT409' USING MESSAGE='계약 소속을 확인해 주세요.'; END IF;

  INSERT INTO private.payment_changes(revision,center_id,contract_id,action,base,due_on,closed,changed_by)
    VALUES(version,p_center_id,p_contract_id,p_action,account.base,account.due_on,coalesce(account.closed,false),actor);
  IF p_action IN ('pay','refund') THEN
    INSERT INTO private.payment_entries(center_id,contract_id,batch,kind,method,amount,occurred_on,receipt_id,created_by)
    VALUES(p_center_id,p_contract_id,version,p_action,coalesce(entry.method,p_method),p_amount,p_date,entry.id,actor);
  ELSIF p_action='full' THEN
    INSERT INTO private.payment_entries(center_id,contract_id,batch,kind,method,amount,occurred_on,receipt_id,created_by)
      SELECT center_id,contract_id,version,'full',method,available,p_date,id,actor
      FROM private.refundable_receipts WHERE center_id=p_center_id AND contract_id=p_contract_id AND available>0;
  END IF;
END
$$;

-- 환불이 다음 달에 발생해도 원계약의 매출·정산 월을 바꾸지 않는다.
CREATE OR REPLACE FUNCTION public.center_collection_report(p_center_id uuid,p_month date)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $$
DECLARE
  report jsonb:=public.center_operating_report(p_center_id,p_month);
  totals jsonb;
BEGIN
  SELECT coalesce(jsonb_object_agg(method,jsonb_build_object('paid',paid,'refunded',refunded)),'{}')
    INTO totals FROM (
      SELECT method,coalesce(sum(amount) FILTER (WHERE kind='pay'),0) AS paid,
        coalesce(sum(amount) FILTER (WHERE kind<>'pay'),0) AS refunded
      FROM private.payment_entries WHERE center_id=p_center_id AND voided_at IS NULL
        AND occurred_on>=p_month AND occurred_on<p_month+interval '1 month' GROUP BY method
    ) t;
  RETURN report||jsonb_build_object('collections',totals);
END
$$;

REVOKE ALL ON FUNCTION public.member_payment_book(uuid,uuid),
  public.manage_member_payment(uuid,uuid,text,text,integer,text,date,date,uuid),
  public.center_collection_report(uuid,date) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.member_payment_book(uuid,uuid),
  public.manage_member_payment(uuid,uuid,text,text,integer,text,date,date,uuid),
  public.center_collection_report(uuid,date) TO authenticated;
NOTIFY pgrst,'reload schema';
COMMIT;
