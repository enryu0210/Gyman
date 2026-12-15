-- 0043의 선점 기록을 그대로 사용해 승인 대기 중에도 수업 도중 다른 신청을 막는다.
BEGIN;
SET LOCAL lock_timeout = '5s';

-- UUID의 동등 비교와 시간 구간 겹침을 같은 GiST 인덱스로 검사한다.
CREATE SCHEMA IF NOT EXISTS extensions;
CREATE EXTENSION IF NOT EXISTS btree_gist WITH SCHEMA extensions;

-- 기존 선점이 바뀌는 도중에 일부 계약만 새 규칙을 적용받지 않도록 한다.
LOCK TABLE public.pt_contracts, public.sessions IN SHARE ROW EXCLUSIVE MODE;

-- 앱의 기본 수업 길이와 맞춘다. UTC로 고정해 DB 연결의 시간대가 달라도
-- 동일한 구간을 계산하고, 종료 시각은 제외해 연달아 수업할 수 있게 한다.
ALTER TABLE private.booking_slots
  ADD COLUMN IF NOT EXISTS occupied_at tsrange GENERATED ALWAYS AS (
    tsrange(start_minute AT TIME ZONE 'UTC',
            (start_minute AT TIME ZONE 'UTC') + interval '50 minutes', '[)')
  ) STORED NOT NULL CHECK (NOT isempty(occupied_at));

-- 기존 데이터가 겹치면 임의로 정리하지 않고 0043의 제약까지 그대로 되돌린다.
DO $$
BEGIN
  ALTER TABLE private.booking_slots
    DROP CONSTRAINT IF EXISTS booking_slots_trainer_time,
    DROP CONSTRAINT IF EXISTS booking_slots_member_time,
    DROP CONSTRAINT IF EXISTS booking_slots_trainer_overlap,
    DROP CONSTRAINT IF EXISTS booking_slots_member_overlap;

  ALTER TABLE private.booking_slots
    ADD CONSTRAINT booking_slots_trainer_overlap
      EXCLUDE USING gist (trainer_id WITH =, occupied_at WITH &&),
    ADD CONSTRAINT booking_slots_member_overlap
      EXCLUDE USING gist (member_id WITH =, occupied_at WITH &&);
EXCEPTION WHEN exclusion_violation THEN
  RAISE EXCEPTION '기존 수업 시간이 겹칩니다. 일정을 확인하고 0044를 다시 실행하세요.';
END;
$$;

-- 0043의 트리거와 권한을 유지하면서 구간 충돌도 기존 앱이 아는 오류로 전달한다.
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

  -- 계약에 등록된 두 사람만 사용한다. 승인과 시간 변경은 본인 선점 한 건을 갱신한다.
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
EXCEPTION WHEN exclusion_violation THEN
  -- DB의 원래 오류에는 다른 사람의 식별자와 일정이 포함될 수 있다.
  RAISE SQLSTATE 'PT409' USING MESSAGE = '다른 신청이나 예약과 시간이 겹칩니다. 다른 시간을 선택해 주세요.';
END;
$$;

REVOKE ALL ON FUNCTION private.sync_booking_slot() FROM PUBLIC, anon, authenticated;
COMMIT;
