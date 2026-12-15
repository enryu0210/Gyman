-- 0045 적용 후 로컬 테스트 DB 전용. 가상 계정과 계약은 검증이 끝나면 모두 되돌린다.
BEGIN;

CREATE FUNCTION pg_temp.expect_conflict(contract uuid, starts_at timestamptz, state session_status)
RETURNS void LANGUAGE plpgsql AS $$
BEGIN
  INSERT INTO public.sessions (contract_id, scheduled_at, status)
  VALUES (contract, starts_at, state);
  RAISE EXCEPTION '중복 예약이 저장되었습니다. % %', starts_at, state;
EXCEPTION WHEN SQLSTATE 'PT409' THEN
  RETURN;
END;
$$;

DO $$
DECLARE
  trainer_a uuid := gen_random_uuid();
  trainer_b uuid := gen_random_uuid();
  member_a uuid := gen_random_uuid();
  member_b uuid := gen_random_uuid();
  aa uuid := gen_random_uuid();
  ab uuid := gen_random_uuid();
  ba uuid := gen_random_uuid();
  bb uuid := gen_random_uuid();
  renewal uuid := gen_random_uuid();
  first_id uuid := gen_random_uuid();
  second_id uuid := gen_random_uuid();
  start_at timestamptz := ((current_date + 5) + time '15:00') AT TIME ZONE 'UTC';
  next_at timestamptz := start_at + interval '50 minutes';
  midnight timestamptz := '2035-12-31 23:40:00+00';
BEGIN
  INSERT INTO auth.users(id) VALUES (trainer_a), (trainer_b);
  INSERT INTO public.trainer_profiles(user_id, name)
  VALUES (trainer_a, '트레이너 가'), (trainer_b, '트레이너 나');
  -- 근무 시간 검사를 통과해야 기존의 겹침 검사를 독립적으로 검증할 수 있다.
  INSERT INTO public.trainer_working_hours(trainer_id, weekday, start_minute, end_minute)
  SELECT trainer, day_no, 0, 1440 FROM unnest(ARRAY[trainer_a,trainer_b]) trainer
  CROSS JOIN generate_series(1,7) day_no;
  INSERT INTO public.member_profiles(id, name, created_by_trainer_id)
  VALUES (member_a, '회원 가', trainer_a), (member_b, '회원 나', trainer_b);
  INSERT INTO public.pt_contracts(id, trainer_id, member_id, total_sessions, start_date)
  VALUES (aa, trainer_a, member_a, 10, current_date),
         (ab, trainer_a, member_b, 10, current_date),
         (ba, trainer_b, member_a, 10, current_date),
         (bb, trainer_b, member_b, 10, current_date),
         (renewal, trainer_a, member_a, 10, current_date);

  -- 첫 신청이 승인 전부터 두 사람의 시간을 선점한다. 초와 시간대 표기로 우회할 수 없다.
  INSERT INTO public.sessions(id, contract_id, scheduled_at, status)
  VALUES (first_id, aa, start_at, 'requested');
  PERFORM pg_temp.expect_conflict(aa, start_at, 'requested');
  PERFORM pg_temp.expect_conflict(renewal, start_at, 'requested');
  PERFORM pg_temp.expect_conflict(ab, ((current_date + 6) + time '00:00:59')
                                 AT TIME ZONE 'Asia/Seoul', 'scheduled');
  PERFORM pg_temp.expect_conflict(ba, start_at, 'scheduled');

  -- 트레이너만 같거나 회원만 같아도 앞뒤 1분의 겹침까지 차단한다.
  PERFORM pg_temp.expect_conflict(ab, start_at + interval '30 minutes', 'requested');
  PERFORM pg_temp.expect_conflict(ab, start_at - interval '49 minutes', 'scheduled');
  PERFORM pg_temp.expect_conflict(ba, start_at - interval '30 minutes', 'requested');
  PERFORM pg_temp.expect_conflict(ba, next_at - interval '1 second', 'scheduled');
  -- 종료와 시작이 맞닿거나 두 사람 모두 다르면 수업을 잡을 수 있다.
  INSERT INTO public.sessions(contract_id, scheduled_at, status)
  VALUES (aa, start_at - interval '50 minutes', 'scheduled');
  INSERT INTO public.sessions(contract_id, scheduled_at, status) VALUES (bb, start_at, 'scheduled');

  -- 승인 시 자기 자신과 충돌하지 않는다. 다른 신청을 옮기다가 실패하면 원래 시간도 남는다.
  UPDATE public.sessions SET status = 'scheduled' WHERE id = first_id;
  INSERT INTO public.sessions(id, contract_id, scheduled_at, status)
  VALUES (second_id, ab, next_at, 'requested');
  BEGIN
    UPDATE public.sessions SET scheduled_at = start_at + interval '30 minutes',
                               status = 'scheduled' WHERE id = second_id;
    RAISE EXCEPTION '사용 중인 시각으로 승인되었습니다.';
  EXCEPTION WHEN SQLSTATE 'PT409' THEN NULL;
  END;
  IF NOT EXISTS (SELECT 1 FROM public.sessions
                  WHERE id = second_id AND status = 'requested' AND scheduled_at = next_at) THEN
    RAISE EXCEPTION '변경 실패 후 원래 신청이 사라졌습니다.';
  END IF;
  PERFORM pg_temp.expect_conflict(aa, next_at, 'scheduled');

  -- 철회·거절은 삭제, 취소는 상태 전환이다. 두 경우 모두 시간이 다시 열린다.
  DELETE FROM public.sessions WHERE id = second_id;
  UPDATE public.sessions SET scheduled_at = next_at WHERE id = first_id;
  INSERT INTO public.sessions(id, contract_id, scheduled_at, status)
  VALUES (second_id, aa, start_at, 'requested');
  UPDATE public.sessions SET status = 'canceled' WHERE id = first_id;
  UPDATE public.sessions SET scheduled_at = next_at + interval '20 minutes',
                             status = 'scheduled' WHERE id = second_id;
  BEGIN
    UPDATE public.sessions SET status = 'scheduled' WHERE id = first_id;
    RAISE EXCEPTION '다시 예약된 시각으로 기존 예약이 복원되었습니다.';
  EXCEPTION WHEN SQLSTATE 'PT409' THEN NULL;
  END;
  UPDATE public.sessions SET status = 'late_cancel' WHERE id = second_id;
  UPDATE public.sessions SET status = 'scheduled' WHERE id = first_id;

  -- 계약 담당자가 바뀌면 기존 예약의 선점 대상도 같이 옮겨야 한다.
  UPDATE public.pt_contracts SET trainer_id = trainer_b WHERE id = aa;
  PERFORM pg_temp.expect_conflict(bb, next_at + interval '20 minutes', 'requested');
  INSERT INTO public.sessions(contract_id, scheduled_at, status)
  VALUES (ab, next_at + interval '20 minutes', 'requested');
  BEGIN
    UPDATE public.pt_contracts SET trainer_id = trainer_a WHERE id = aa;
    RAISE EXCEPTION '시간이 겹치는 담당자에게 계약이 이관되었습니다.';
  EXCEPTION WHEN exclusion_violation THEN NULL;
  END;

  -- 수업 이력은 보존하되 이후 같은 시작 시각의 활성 예약으로 집계하지 않는다.
  UPDATE public.sessions SET status = 'done' WHERE id = first_id;
  INSERT INTO public.sessions(contract_id, scheduled_at, status) VALUES (ba, next_at, 'no_show');
  INSERT INTO public.sessions(contract_id, scheduled_at, status) VALUES (ba, next_at, 'scheduled');
  PERFORM pg_temp.expect_conflict(aa, next_at, 'requested');

  -- 트레이너가 자정 너머로 직접 잡은 수업도 다음 날 첫 30분을 선점한다.
  INSERT INTO public.sessions(contract_id, scheduled_at, status) VALUES (aa, midnight, 'scheduled');
  PERFORM pg_temp.expect_conflict(ba, '2036-01-01 00:29+00', 'scheduled');
  INSERT INTO public.sessions(contract_id, scheduled_at, status)
  VALUES (ba, '2036-01-01 00:30+00', 'scheduled');
  DELETE FROM public.sessions WHERE contract_id = aa AND scheduled_at = midnight;
  INSERT INTO public.sessions(contract_id, scheduled_at, status)
  VALUES (ba, midnight - interval '10 minutes', 'scheduled');
END;
$$;

ROLLBACK;
