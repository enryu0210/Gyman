-- 인수인계가 바꾸는 담당자와 계약 판매자·실제 수업 진행자를 분리한다.
BEGIN;
SET LOCAL lock_timeout='5s';

CREATE TABLE IF NOT EXISTS private.settlement_sources (
  kind text NOT NULL CHECK (kind IN ('sale','lesson')),
  source_id uuid NOT NULL,
  contract_id uuid NOT NULL,
  center_id uuid NOT NULL,
  member_id uuid NOT NULL,
  registered_at timestamp NOT NULL,
  original_trainer_id uuid,
  trainer_id uuid,
  price_override bigint CHECK (price_override BETWEEN 0 AND 2147483647),
  corrected_at timestamptz,
  locked_month date,
  PRIMARY KEY (kind,source_id)
);
CREATE INDEX IF NOT EXISTS settlement_sources_center ON private.settlement_sources(center_id,locked_month);
ALTER TABLE private.settlement_sources ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON private.settlement_sources FROM PUBLIC,anon,authenticated;

-- 회원·센터를 서버에서 고정한다. 계약 담당자 변경이나 완료 기록의 본문 수정은 새 실적이 아니다.
CREATE OR REPLACE FUNCTION private.capture_settlement_source() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE
  role_id uuid;
  contract_key uuid;
  event_time timestamp;
  event_kind text;
BEGIN
  IF TG_TABLE_NAME='pt_contracts' THEN
    event_kind:='sale';
    role_id:=NEW.trainer_id;
    contract_key:=NEW.id;
    event_time:=CASE WHEN auth.uid() IS NULL THEN NEW.created_at ELSE statement_timestamp() END
      AT TIME ZONE 'Asia/Seoul';
  ELSE
    IF NEW.status<>'done' THEN RETURN NEW; END IF;
    event_kind:='lesson';
    -- 앱의 수업 완료는 로그인한 트레이너가 기록한다. 대강은 관리자만 별도로 정정한다.
    role_id:=coalesce(auth.uid(),NEW.recorded_by_trainer_id);
    contract_key:=NEW.contract_id;
    event_time:=NEW.scheduled_at AT TIME ZONE 'UTC';
  END IF;
  INSERT INTO private.settlement_sources(kind,source_id,contract_id,center_id,member_id,
                                        registered_at,original_trainer_id,trainer_id)
    SELECT event_kind,NEW.id,c.id,m.center_id,m.id,event_time,t.user_id,t.user_id
    FROM public.pt_contracts c JOIN public.member_profiles m ON m.id=c.member_id
    LEFT JOIN public.trainer_profiles t ON t.user_id=role_id AND t.center_id=m.center_id
    WHERE c.id=contract_key AND m.center_id IS NOT NULL
      AND (c.center_id IS NULL OR c.center_id=m.center_id)
    ON CONFLICT (kind,source_id) DO NOTHING;
  RETURN NEW;
END
$$;
REVOKE ALL ON FUNCTION private.capture_settlement_source() FROM PUBLIC,anon,authenticated;
DROP TRIGGER IF EXISTS capture_sale ON public.pt_contracts;
CREATE TRIGGER capture_sale AFTER INSERT ON public.pt_contracts
  FOR EACH ROW EXECUTE FUNCTION private.capture_settlement_source();
DROP TRIGGER IF EXISTS capture_lesson ON public.sessions;
CREATE TRIGGER capture_lesson AFTER INSERT OR UPDATE OF status ON public.sessions
  FOR EACH ROW EXECUTE FUNCTION private.capture_settlement_source();

-- 기존 계약은 등록 후 인계가 없을 때만 담당자를 판매자로 본다. 불확실한 건은 관리자 확인 대상으로 남긴다.
INSERT INTO private.settlement_sources(kind,source_id,contract_id,center_id,member_id,
                                      registered_at,original_trainer_id,trainer_id)
  SELECT 'sale',c.id,c.id,m.center_id,m.id,c.created_at AT TIME ZONE 'Asia/Seoul',t.user_id,t.user_id
  FROM public.pt_contracts c JOIN public.member_profiles m ON m.id=c.member_id
  LEFT JOIN public.trainer_profiles t ON t.user_id=c.trainer_id AND t.center_id=m.center_id
    AND NOT EXISTS (SELECT 1 FROM private.member_handovers h
       WHERE h.member_id=m.id AND h.created_at>=c.created_at)
  WHERE m.center_id IS NOT NULL AND (c.center_id IS NULL OR c.center_id=m.center_id)
  ON CONFLICT (kind,source_id) DO NOTHING;

-- 수업 시각은 예약과 같은 벽시계 값이다. 기존 기록자가 없으면 현재 담당자에게 넘기지 않는다.
INSERT INTO private.settlement_sources(kind,source_id,contract_id,center_id,member_id,
                                      registered_at,original_trainer_id,trainer_id)
  SELECT 'lesson',s.id,c.id,m.center_id,m.id,s.scheduled_at AT TIME ZONE 'UTC',t.user_id,t.user_id
  FROM public.sessions s JOIN public.pt_contracts c ON c.id=s.contract_id
  JOIN public.member_profiles m ON m.id=c.member_id
  LEFT JOIN public.trainer_profiles t ON t.user_id=s.recorded_by_trainer_id AND t.center_id=m.center_id
  WHERE s.status='done' AND m.center_id IS NOT NULL AND (c.center_id IS NULL OR c.center_id=m.center_id)
  ON CONFLICT (kind,source_id) DO NOTHING;

-- 취소·노쇼·지각 취소는 차감 여부와 무관하게 수업료에서 제외한다.
-- 이미 확정한 수업의 날짜를 다른 달로 수정해도 두 달 모두에 지급되지 않도록 한다.
CREATE OR REPLACE VIEW private.settlement_activity WITH (security_invoker=true) AS
SELECT x.center_id,x.kind,x.source_id,x.member_id,t.user_id AS trainer_id,
       x.original_trainer_id,x.corrected_at,x.locked_month,
       CASE WHEN x.kind='sale' THEN x.registered_at ELSE s.scheduled_at AT TIME ZONE 'UTC' END AS earned_at,
       CASE WHEN x.kind='sale' THEN coalesce(x.price_override,CASE WHEN c.price>=0 THEN c.price END) END AS price
FROM private.settlement_sources x
JOIN public.pt_contracts c ON c.id=x.contract_id AND c.member_id=x.member_id AND c.deleted_at IS NULL
JOIN public.member_profiles m ON m.id=x.member_id AND m.center_id=x.center_id
LEFT JOIN public.trainer_profiles t ON t.user_id=x.trainer_id AND t.center_id=x.center_id
LEFT JOIN public.sessions s ON x.kind='lesson' AND s.id=x.source_id AND s.contract_id=c.id
WHERE (c.center_id IS NULL OR c.center_id=x.center_id) AND (x.kind='sale' OR s.status='done');
REVOKE ALL ON private.settlement_activity FROM PUBLIC,anon,authenticated;

-- 대시보드의 현재 담당 회원 수와 노쇼율은 계약에서, 누적 판매액과 진행 횟수는 실적에서 읽는다.
CREATE OR REPLACE FUNCTION public.admin_performance_credits()
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $$
DECLARE
  center uuid:=public.current_admin_center_id();
BEGIN
  PERFORM private.require_center_manager(center);
  RETURN (SELECT coalesce(jsonb_agg(r),'[]'::jsonb) FROM (
    SELECT a.trainer_id,t.name,coalesce(sum(a.price),0) AS revenue,
      count(*) FILTER(WHERE a.kind='lesson') AS done_count
    FROM private.settlement_activity a LEFT JOIN public.trainer_profiles t ON t.user_id=a.trainer_id
    WHERE a.center_id=center GROUP BY a.trainer_id,t.name
  ) r);
END
$$;
REVOKE ALL ON FUNCTION public.admin_performance_credits() FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.admin_performance_credits() TO authenticated;
NOTIFY pgrst,'reload schema';
COMMIT;
