-- 급여 관련 이의는 서비스 운영자도 열람하는 일반 문의함과 분리한다.
BEGIN;
SET LOCAL lock_timeout='5s';

CREATE TABLE IF NOT EXISTS private.settlement_appeals (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  closing_id uuid NOT NULL REFERENCES private.settlement_closings(id),
  trainer_id uuid NOT NULL,
  item jsonb,
  reason text NOT NULL CHECK (char_length(reason) BETWEEN 1 AND 1000),
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  answer text CHECK (char_length(answer) BETWEEN 1 AND 1000),
  answered_by uuid,
  answered_at timestamptz,
  CHECK ((answer IS NULL)=(answered_by IS NULL) AND (answer IS NULL)=(answered_at IS NULL))
);
-- 통신 재시도로 같은 확정본의 미처리 건이 중복되면 관리자가 답변할 대상을 구분할 수 없다.
CREATE UNIQUE INDEX IF NOT EXISTS settlement_appeals_pending
  ON private.settlement_appeals(closing_id,trainer_id) WHERE answered_at IS NULL;
CREATE INDEX IF NOT EXISTS settlement_appeals_owner ON private.settlement_appeals(trainer_id,closing_id);
ALTER TABLE private.settlement_appeals ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON private.settlement_appeals FROM PUBLIC,anon,authenticated;

CREATE OR REPLACE FUNCTION private.require_settlement_trainer() RETURNS uuid
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $$
DECLARE
  center uuid;
BEGIN
  SELECT t.center_id INTO center FROM public.trainer_profiles t
    JOIN public.centers c ON c.id=t.center_id AND c.deleted_at IS NULL
    WHERE t.user_id=auth.uid() AND t.deleted_at IS NULL;
  IF center IS NULL OR public.is_my_trainer_paused() OR private.is_service_operator() THEN
    RAISE SQLSTATE '42501' USING MESSAGE='소속 센터에서 활동 중인 트레이너만 이용할 수 있습니다.';
  END IF;
  RETURN center;
END
$$;

-- 확정본에서 허용한 필드만 내보낸다. 인계가 끝난 회원이나 다른 직원의 식별자를 돌려주지 않는다.
CREATE OR REPLACE FUNCTION private.personal_statement(p_snapshot jsonb,p_user uuid)
RETURNS jsonb LANGUAGE sql STABLE SET search_path='' AS $$
  SELECT jsonb_build_object(
    'sales',t->'sales','contracts',t->'contracts','lessons',t->'lessons',
    'bps',t->'bps','fee',t->'fee','incentive',t->'incentive','teaching',t->'teaching',
    'items',coalesce((
      SELECT jsonb_agg(jsonb_build_object(
        'kind',i->'kind','earned_at',i->'earned_at','price',i->'price','adjusted',i->'adjusted'
      ) ORDER BY n)
      FROM jsonb_array_elements(p_snapshot->'items') WITH ORDINALITY AS rows(i,n)
      WHERE i->>'trainer_id'=p_user::text
    ),'[]'::jsonb)
  )
  FROM jsonb_array_elements(p_snapshot->'trainers') t WHERE t->>'id'=p_user::text
$$;

-- 취소된 확정본도 이의와 답변은 보존한다. 재확정된 달의 새 금액과 혼동하지 않게 구분한다.
CREATE OR REPLACE VIEW private.settlement_appeal_details WITH (security_invoker=true) AS
SELECT c.center_id,c.period,a.trainer_id,a.created_at,a.answered_at,
  jsonb_build_object('id',a.id,'month',c.period,'closed_at',c.closed_at,
    'withdrawn',c.reopened_at IS NOT NULL,'item',a.item,'reason',a.reason,
    'created_at',a.created_at,'answer',a.answer,'answered_at',a.answered_at) AS detail
FROM private.settlement_appeals a JOIN private.settlement_closings c ON c.id=a.closing_id;
REVOKE ALL ON private.settlement_appeal_details FROM PUBLIC,anon,authenticated;

CREATE OR REPLACE FUNCTION public.my_settlement(p_month date DEFAULT NULL)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $$
DECLARE
  center uuid:=private.require_settlement_trainer();
  me uuid:=auth.uid();
  months jsonb;
  selected date;
  statement jsonb;
  history jsonb;
BEGIN
  IF p_month IS NOT NULL AND (NOT isfinite(p_month) OR extract(day FROM p_month)<>1) THEN
    RAISE SQLSTATE 'PT400' USING MESSAGE='정산 월을 확인해 주세요.';
  END IF;
  -- 이의가 남은 달은 확정 취소 후에도 목록에 둔다. 활동이 없어 0원인 경우도 누락을 신고할 수 있다.
  SELECT coalesce(jsonb_agg(period ORDER BY period DESC),'[]'::jsonb),coalesce(p_month,max(period))
    INTO months,selected FROM (
      SELECT c.period FROM private.settlement_closings c WHERE c.center_id=center AND c.reopened_at IS NULL
        AND c.snapshot->'trainers' @> jsonb_build_array(jsonb_build_object('id',me))
      UNION
      SELECT d.period FROM private.settlement_appeal_details d WHERE d.center_id=center AND d.trainer_id=me
    ) periods;
  SELECT private.personal_statement(c.snapshot,me)||jsonb_build_object('id',c.id,'closed_at',c.closed_at)
    INTO statement FROM private.settlement_closings c
    WHERE c.center_id=center AND c.period=selected AND c.reopened_at IS NULL;
  SELECT coalesce(jsonb_agg(d.detail ORDER BY d.created_at DESC),'[]'::jsonb) INTO history
    FROM private.settlement_appeal_details d
    WHERE d.center_id=center AND d.trainer_id=me AND d.period=selected;
  RETURN jsonb_build_object('months',months,'month',selected,'statement',statement,'appeals',history);
END
$$;

CREATE OR REPLACE FUNCTION public.submit_settlement_appeal(
  p_closing_id uuid,p_reason text,p_item_index integer DEFAULT NULL
) RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE
  center uuid:=private.require_settlement_trainer();
  reason_text text:=regexp_replace(p_reason,'^[[:space:]]+|[[:space:]]+$','','g');
  statement jsonb;
  chosen jsonb;
BEGIN
  -- 확정 취소와 접수가 겹쳐도 사용자가 본 확정본 하나에만 연결한다.
  SELECT private.personal_statement(c.snapshot,auth.uid()) INTO statement
    FROM private.settlement_closings c
    WHERE c.center_id=center AND c.id=p_closing_id AND c.reopened_at IS NULL FOR SHARE;
  IF statement IS NULL THEN
    RAISE SQLSTATE 'PT409' USING MESSAGE='정산이 변경되었습니다. 최신 확정 내역을 확인해 주세요.';
  END IF;
  -- 화면의 본인 항목 순서만 받는다. 날짜와 금액은 조작할 수 없도록 서버에서 다시 가져온다.
  IF p_item_index IS NOT NULL THEN
    chosen:=statement->'items'->p_item_index;
    IF p_item_index<0 OR chosen IS NULL THEN
      RAISE SQLSTATE 'PT400' USING MESSAGE='이의를 제기할 항목을 확인해 주세요.';
    END IF;
  END IF;
  IF reason_text IS NULL OR char_length(reason_text) NOT BETWEEN 1 AND 1000 THEN
    RAISE SQLSTATE 'PT400' USING MESSAGE='이의 사유를 1~1,000자로 입력해 주세요.';
  END IF;
  INSERT INTO private.settlement_appeals(closing_id,trainer_id,item,reason)
    VALUES(p_closing_id,auth.uid(),chosen,reason_text)
    ON CONFLICT(closing_id,trainer_id) WHERE answered_at IS NULL DO NOTHING;
  IF NOT FOUND THEN RAISE SQLSTATE 'PT409' USING MESSAGE='이미 답변을 기다리는 이의가 있습니다.'; END IF;
END
$$;

-- 대시보드 배지에는 이의 사유와 답변 본문을 전송하지 않는다.
CREATE OR REPLACE FUNCTION public.pending_settlement_appeal_count(p_center_id uuid)
RETURNS bigint LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $$
BEGIN
  PERFORM private.require_center_manager(p_center_id);
  RETURN (SELECT count(*) FROM private.settlement_appeals a
    JOIN private.settlement_closings c ON c.id=a.closing_id
    WHERE c.center_id=p_center_id AND a.answered_at IS NULL);
END
$$;

CREATE OR REPLACE FUNCTION public.center_settlement_appeals(p_center_id uuid)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $$
BEGIN
  PERFORM private.require_center_manager(p_center_id);
  RETURN (
    SELECT coalesce(jsonb_agg(d.detail||jsonb_build_object('trainer',coalesce(t.name,'이전 트레이너'))
      ORDER BY (d.answered_at IS NULL) DESC,d.created_at DESC),'[]'::jsonb)
    FROM private.settlement_appeal_details d LEFT JOIN public.trainer_profiles t
      ON t.user_id=d.trainer_id AND t.center_id=d.center_id
    WHERE d.center_id=p_center_id
  );
END
$$;

CREATE OR REPLACE FUNCTION public.answer_settlement_appeal(p_center_id uuid,p_id uuid,p_answer text)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE
  reply text:=regexp_replace(p_answer,'^[[:space:]]+|[[:space:]]+$','','g');
BEGIN
  PERFORM private.require_center_manager(p_center_id);
  IF reply IS NULL OR char_length(reply) NOT BETWEEN 1 AND 1000 THEN
    RAISE SQLSTATE 'PT400' USING MESSAGE='답변을 1~1,000자로 입력해 주세요.';
  END IF;
  -- 답변으로 확정 금액을 바꾸지 않는다. 정정은 기존 확정 취소·검토·재확정 절차를 따른다.
  UPDATE private.settlement_appeals a SET answer=reply,answered_by=auth.uid(),answered_at=clock_timestamp()
    FROM private.settlement_closings c
    WHERE a.id=p_id AND a.closing_id=c.id AND c.center_id=p_center_id AND a.answered_at IS NULL;
  IF NOT FOUND THEN RAISE SQLSTATE 'PT409' USING MESSAGE='이미 답변했거나 확인할 수 없는 이의입니다.'; END IF;
END
$$;

REVOKE ALL ON FUNCTION private.require_settlement_trainer(),private.personal_statement(jsonb,uuid)
  FROM PUBLIC,anon,authenticated;
REVOKE ALL ON FUNCTION public.my_settlement(date),public.submit_settlement_appeal(uuid,text,integer),
  public.pending_settlement_appeal_count(uuid),public.center_settlement_appeals(uuid),
  public.answer_settlement_appeal(uuid,uuid,text)
  FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.my_settlement(date),public.submit_settlement_appeal(uuid,text,integer),
  public.pending_settlement_appeal_count(uuid),public.center_settlement_appeals(uuid),
  public.answer_settlement_appeal(uuid,uuid,text) TO authenticated;
NOTIFY pgrst,'reload schema';
COMMIT;
