-- 연락은 실제 수납과 다른 사건이다. 납부 약속으로 원래 예정일을 바꾸거나 입금을 만들지 않는다.
BEGIN;
SET LOCAL lock_timeout='5s';

CREATE TABLE IF NOT EXISTS private.receivable_contacts (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  center_id uuid NOT NULL,
  contract_id uuid NOT NULL,
  contacted_on date NOT NULL,
  channel text NOT NULL CHECK (channel IN ('phone','text','chat','visit')),
  result text NOT NULL CHECK (result IN ('reached','missed')),
  note text NOT NULL CHECK (char_length(note)<=500),
  promised_on date,
  follow_up_on date,
  created_by uuid NOT NULL,
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  voided_by uuid,
  voided_at timestamptz,
  FOREIGN KEY (center_id,contract_id) REFERENCES private.payment_accounts(center_id,contract_id),
  CHECK ((voided_at IS NULL)=(voided_by IS NULL))
);
CREATE INDEX IF NOT EXISTS receivable_contact_order ON private.receivable_contacts
  (center_id,contract_id,created_at DESC,id DESC) WHERE voided_at IS NULL;
ALTER TABLE private.receivable_contacts ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON private.receivable_contacts FROM PUBLIC,anon,authenticated;

-- 목록에는 최신 일정과 연락 결과만 싣는다. 상담 메모는 해당 회원 상세를 열 때만 전달한다.
CREATE OR REPLACE FUNCTION public.member_recovery_book(p_center_id uuid,p_member_id uuid DEFAULT NULL)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $$
DECLARE
  book jsonb:=public.member_payment_book(p_center_id,p_member_id);
  items jsonb;
BEGIN
  SELECT coalesce(jsonb_agg(item||jsonb_build_object('contacts',(
    SELECT coalesce(jsonb_agg(row_data ORDER BY created_at DESC,id DESC),'[]')
    FROM (
      SELECT h.created_at,h.id,
        jsonb_build_object('id',h.id,'date',h.contacted_on,'channel',h.channel,'result',h.result,
          'promised',h.promised_on,'follow_up',h.follow_up_on)
        || CASE WHEN p_member_id IS NULL THEN '{}'::jsonb
            ELSE jsonb_build_object('note',h.note,'author',coalesce(a.name,'센터 관리자')) END AS row_data
      FROM private.receivable_contacts h
      LEFT JOIN public.admin_profiles a ON a.user_id=h.created_by AND a.center_id=h.center_id AND a.deleted_at IS NULL
      WHERE h.center_id=p_center_id AND h.contract_id=(item->>'id')::uuid
        AND NOT (item->>'archived')::boolean AND h.voided_at IS NULL
      ORDER BY h.created_at DESC,h.id DESC
      LIMIT CASE WHEN p_member_id IS NULL THEN 1 END
    ) history
  )) ORDER BY position),'[]') INTO items
  FROM jsonb_array_elements(book->'contracts') WITH ORDINALITY c(item,position);
  RETURN jsonb_set(book,'{contracts}',items);
END
$$;

CREATE OR REPLACE FUNCTION public.manage_receivable_contact(
  p_center_id uuid,p_contract_id uuid,p_revision text,p_action text,
  p_date date DEFAULT NULL,p_channel text DEFAULT NULL,p_result text DEFAULT NULL,
  p_note text DEFAULT NULL,p_promised date DEFAULT NULL,p_follow_up date DEFAULT NULL,
  p_contact_id uuid DEFAULT NULL
) RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE
  account private.payment_accounts%ROWTYPE;
  previous private.receivable_contacts%ROWTYPE;
  today date:=(now() AT TIME ZONE 'Asia/Seoul')::date;
  actor uuid:=auth.uid();
  memo text:=btrim(coalesce(p_note,''));
  paid bigint;
BEGIN
  PERFORM private.require_center_manager(p_center_id);
  -- 수납과 같은 순서로 잠근다. 다른 관리자의 입금 또는 새 연락을 확인하지 않고 덮어쓰지 않게 한다.
  PERFORM 1 FROM private.payment_contracts WHERE center_id=p_center_id AND contract_id=p_contract_id FOR UPDATE;
  IF NOT FOUND THEN RAISE SQLSTATE 'PT409' USING MESSAGE='계약 소속과 상태를 다시 확인해 주세요.'; END IF;
  SELECT * INTO account FROM private.payment_accounts WHERE center_id=p_center_id AND contract_id=p_contract_id FOR UPDATE;
  IF NOT FOUND OR account.revision::text IS DISTINCT FROM p_revision THEN
    RAISE SQLSTATE 'PT409' USING MESSAGE='수납 또는 연락 기록이 변경됐습니다. 최신 내역을 확인해 주세요.';
  END IF;
  SELECT * INTO previous FROM private.receivable_contacts
    WHERE center_id=p_center_id AND contract_id=p_contract_id AND voided_at IS NULL
    ORDER BY created_at DESC,id DESC LIMIT 1;

  IF p_action='void' THEN
    -- 최신 오입력만 취소해 이전의 약속과 연락 일정을 함께 복구한다.
    IF p_contact_id IS NULL OR previous.id IS DISTINCT FROM p_contact_id THEN
      RAISE SQLSTATE 'PT409' USING MESSAGE='가장 최근 연락 기록부터 확인해 주세요.';
    END IF;
    UPDATE private.receivable_contacts SET voided_by=actor,voided_at=clock_timestamp() WHERE id=previous.id;
  ELSIF p_action='record' THEN
    SELECT coalesce(sum(amount),0) INTO paid FROM private.payment_entries
      WHERE center_id=p_center_id AND contract_id=p_contract_id AND kind='pay' AND voided_at IS NULL;
    IF account.closed OR account.base<=paid THEN
      RAISE SQLSTATE 'PT409' USING MESSAGE='남은 미수금이 없습니다.';
    END IF;
    IF p_channel IS NULL OR p_channel NOT IN ('phone','text','chat','visit')
       OR p_result IS NULL OR p_result NOT IN ('reached','missed')
       OR char_length(memo)>500 OR memo ~ '[[:cntrl:]]'
       OR p_date IS NULL OR p_date NOT BETWEEN date '0001-01-01' AND today
       OR p_date<previous.contacted_on THEN
      RAISE SQLSTATE 'PT400' USING MESSAGE='연락일, 수단과 결과를 확인하고 메모는 한 줄 500자 이내로 입력해 주세요.';
    END IF;
    IF p_follow_up NOT BETWEEN p_date AND date '9999-12-31'
       OR (p_promised IS NOT NULL AND p_promised IS DISTINCT FROM previous.promised_on
           AND (p_result='missed' OR p_promised NOT BETWEEN p_date AND date '9999-12-31'))
       OR (p_result='missed' AND p_promised IS DISTINCT FROM previous.promised_on) THEN
      RAISE SQLSTATE 'PT400' USING MESSAGE='일정은 연락일 이후로 지정하고, 부재 시 기존 납부 약속을 유지해 주세요.';
    END IF;
    INSERT INTO private.receivable_contacts(center_id,contract_id,contacted_on,channel,result,note,promised_on,follow_up_on,created_by)
      VALUES(p_center_id,p_contract_id,p_date,p_channel,p_result,memo,p_promised,p_follow_up,actor);
  ELSE
    RAISE SQLSTATE 'PT400' USING MESSAGE='연락 처리 종류를 확인해 주세요.';
  END IF;
  -- 충돌 감지에 쓰는 버전만 변경한다. 청구액·거래일·결제 예정일과 정산 이력에는 손대지 않는다.
  UPDATE private.payment_accounts SET revision=gen_random_uuid() WHERE center_id=p_center_id AND contract_id=p_contract_id;
END
$$;

-- 기준액을 계약마다 한 번만 잡는다. 월중 납부 연기나 청구액 인하가 회수 실적으로 보이지 않도록 한다.
CREATE OR REPLACE FUNCTION private.monthly_recovery(p_center uuid,p_month date,p_through date)
RETURNS jsonb LANGUAGE sql STABLE SET search_path='' AS $$
  WITH anchors AS (
    SELECT DISTINCT ON (h.contract_id) h.contract_id,h.base,h.revision,
      (h.changed_at AT TIME ZONE 'Asia/Seoul')::date AS confirmed
    FROM private.payment_changes h
    WHERE h.center_id=p_center AND h.changed_at<((p_through+1)::timestamp AT TIME ZONE 'Asia/Seoul')
    -- 이월 계약은 전월 마지막 기준액, 신규 계약은 최초 확인 당시의 기준액을 쓴다.
    ORDER BY h.contract_id,
      CASE WHEN h.changed_at<(p_month::timestamp AT TIME ZONE 'Asia/Seoul') THEN h.changed_at END DESC NULLS LAST,
      h.changed_at,h.revision
  ), balances AS (
    SELECT a.contract_id,a.confirmed<p_month AS carried,
      greatest(0,a.base-coalesce(t.prior_paid,0)) AS target,coalesce(t.received,0) AS received
    FROM anchors a
    JOIN private.payment_accounts b ON b.contract_id=a.contract_id AND b.center_id=p_center
    JOIN public.pt_contracts c ON c.id=b.contract_id AND c.member_id=b.member_id
    JOIN public.member_profiles m ON m.id=b.member_id
    LEFT JOIN LATERAL (
      SELECT
        sum(e.amount) FILTER (WHERE e.occurred_on<greatest(p_month,a.confirmed)
          OR (a.confirmed>=p_month AND e.batch=a.revision)) AS prior_paid,
        sum(e.amount-coalesce((
          SELECT sum(r.amount) FROM private.payment_entries r
          WHERE r.receipt_id=e.id AND r.voided_at IS NULL AND r.occurred_on<=p_through
        ),0)) FILTER (WHERE e.occurred_on>=greatest(p_month,a.confirmed)
          AND (a.confirmed<p_month OR e.batch<>a.revision)) AS received
      FROM private.payment_entries e
      WHERE e.center_id=p_center AND e.contract_id=a.contract_id AND e.kind='pay'
        AND e.voided_at IS NULL AND e.occurred_on<=p_through
    ) t ON true
    WHERE (c.deleted_at IS NULL OR c.deleted_at>=(p_month::timestamp AT TIME ZONE 'Asia/Seoul'))
      AND (m.deleted_at IS NULL OR m.deleted_at>=(p_month::timestamp AT TIME ZONE 'Asia/Seoul'))
      AND NOT EXISTS (
        SELECT 1 FROM private.payment_entries f WHERE f.contract_id=a.contract_id AND f.center_id=p_center
          AND f.kind='full' AND f.voided_at IS NULL AND f.occurred_on<p_month
      )
  )
  SELECT jsonb_build_object(
    'opening',coalesce(sum(target) FILTER (WHERE carried),0),
    'new',coalesce(sum(target) FILTER (WHERE NOT carried),0),
    'recovered',coalesce(sum(least(target,received)),0),
    'contracts',count(*) FILTER (WHERE target>0)
  ) FROM balances
$$;

CREATE OR REPLACE FUNCTION public.center_recovery_report(p_center_id uuid,p_month date)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $$
DECLARE
  report jsonb:=public.center_collection_report(p_center_id,p_month);
BEGIN
  -- 기존 리포트가 검사한 센터·월과 한국 날짜 집계 마감일을 그대로 사용한다.
  RETURN report||jsonb_build_object('recovery',private.monthly_recovery(p_center_id,p_month,(report->>'through')::date));
END
$$;

REVOKE ALL ON FUNCTION private.monthly_recovery(uuid,date,date),public.member_recovery_book(uuid,uuid),
  public.manage_receivable_contact(uuid,uuid,text,text,date,text,text,text,date,date,uuid),
  public.center_recovery_report(uuid,date) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.member_recovery_book(uuid,uuid),
  public.manage_receivable_contact(uuid,uuid,text,text,date,text,text,text,date,date,uuid),
  public.center_recovery_report(uuid,date) TO authenticated;
NOTIFY pgrst,'reload schema';
COMMIT;
