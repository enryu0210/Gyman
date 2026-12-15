-- 회원끼리는 일정을 조회할 수 없고, 조회 후 저장하는 사이 다른 신청이 들어올 수 있다.
-- 따라서 신청과 확정이 공유하는 시간에 DB가 직접 유일성을 보장한다.
BEGIN;
SET LOCAL lock_timeout = '5s';

-- 기존 예약을 옮기는 동안 새 신청이 빠지지 않도록 쓰기만 잠시 막는다.
LOCK TABLE public.pt_contracts, public.sessions IN SHARE ROW EXCLUSIVE MODE;
CREATE SCHEMA IF NOT EXISTS private;

-- 계약을 이관할 때도 예약의 담당자가 자동으로 바뀌도록 복합 외래 키를 쓴다.
CREATE UNIQUE INDEX IF NOT EXISTS pt_contracts_booking_parties
  ON public.pt_contracts (id, trainer_id, member_id);

CREATE TABLE IF NOT EXISTS private.booking_slots (
  session_id uuid PRIMARY KEY REFERENCES public.sessions(id)
    ON UPDATE CASCADE ON DELETE CASCADE,
  contract_id uuid NOT NULL,
  trainer_id uuid NOT NULL,
  member_id uuid NOT NULL,
  start_minute timestamptz NOT NULL,
  FOREIGN KEY (contract_id, trainer_id, member_id)
    REFERENCES public.pt_contracts (id, trainer_id, member_id) ON UPDATE CASCADE,
  CONSTRAINT booking_slots_trainer_time UNIQUE (trainer_id, start_minute),
  CONSTRAINT booking_slots_member_time UNIQUE (member_id, start_minute)
);

-- 예약자 정보는 기존 sessions 정책으로만 조회한다. 이 표는 트리거 전용이다.
ALTER TABLE private.booking_slots ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON private.booking_slots FROM PUBLIC, anon, authenticated;

-- 기존 중복을 임의로 거절하거나 취소하면 약속과 잔여 횟수를 훼손할 수 있다.
-- 하나라도 충돌하면 전체를 롤백한다. 점검 쿼리는 docs/booking_conflicts.md 참조.
DO $$
BEGIN
  INSERT INTO private.booking_slots
    (session_id, contract_id, trainer_id, member_id, start_minute)
  SELECT s.id, c.id, c.trainer_id, c.member_id, date_trunc('minute', s.scheduled_at, 'UTC')
  FROM public.sessions s
  JOIN public.pt_contracts c ON c.id = s.contract_id
  WHERE s.status IN ('requested', 'scheduled')
  ON CONFLICT (session_id) DO NOTHING;
EXCEPTION WHEN unique_violation THEN
  RAISE EXCEPTION '기존에 같은 시각의 중복 예약이 있습니다. 일정을 확인하고 0043을 다시 실행하세요.';
END;
$$;

-- AFTER 트리거라 기존 RLS를 통과한 행만 처리한다. 시간 변경 실패 시 기존 선점도 유지된다.
CREATE OR REPLACE FUNCTION private.sync_booking_slot()
RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
AS $$
DECLARE
  parties record;
BEGIN
  IF NEW.status NOT IN ('requested', 'scheduled') THEN
    DELETE FROM private.booking_slots WHERE session_id = NEW.id;
    RETURN NEW;
  END IF;

  -- 앱이 지정한 담당자나 회원 ID를 신뢰하지 않고 계약에서 두 값을 가져온다.
  SELECT trainer_id, member_id INTO STRICT parties
  FROM public.pt_contracts WHERE id = NEW.contract_id;
  INSERT INTO private.booking_slots
    (session_id, contract_id, trainer_id, member_id, start_minute)
  VALUES
    (NEW.id, NEW.contract_id, parties.trainer_id, parties.member_id,
     date_trunc('minute', NEW.scheduled_at, 'UTC'))
  ON CONFLICT (session_id) DO UPDATE SET
    contract_id = EXCLUDED.contract_id,
    trainer_id = EXCLUDED.trainer_id,
    member_id = EXCLUDED.member_id,
    start_minute = EXCLUDED.start_minute;
  RETURN NEW;
EXCEPTION WHEN unique_violation THEN
  -- 상대방 ID 등 DB 오류 상세가 회원에게 전달되지 않도록 예약 충돌만 구분한다.
  RAISE SQLSTATE 'PT409' USING MESSAGE = '이미 신청 또는 예약된 시간입니다. 다른 시간을 선택해 주세요.';
END;
$$;

REVOKE ALL ON FUNCTION private.sync_booking_slot() FROM PUBLIC, anon, authenticated;
DROP TRIGGER IF EXISTS sync_booking_slot ON public.sessions;
CREATE TRIGGER sync_booking_slot
  AFTER INSERT OR UPDATE OF contract_id, scheduled_at, status ON public.sessions
  FOR EACH ROW EXECUTE FUNCTION private.sync_booking_slot();

COMMIT;
