-- 격리 DB 전용. 담당 센터 변경 전후의 목록·배지·처리 범위가 함께 바뀌는지 확인한다.
-- 기존 문의의 소속은 문의를 보낸 사람의 현재 소속으로 다시 추정하지 않는다.
BEGIN;
DO $$
DECLARE
  a uuid := gen_random_uuid();
  b uuid := gen_random_uuid();
  admin_a uuid := gen_random_uuid();
  admin_b uuid := gen_random_uuid();
  no_center uuid := gen_random_uuid();
  coach_b uuid := gen_random_uuid();
  ticket_a uuid;
  ticket_b uuid;
  pending integer;
BEGIN
  INSERT INTO auth.users(id) VALUES (admin_a),(admin_b),(no_center),(coach_b);
  INSERT INTO public.centers(id,name) VALUES (a,'테스트 가'),(b,'테스트 나');
  INSERT INTO public.admin_profiles(user_id,center_id,name)
    VALUES (admin_a,a,'가 관리자'),(admin_b,b,'나 관리자'),(no_center,NULL,'미배정');
  INSERT INTO public.trainer_profiles(user_id,center_id,name) VALUES (coach_b,b,'나 코치');

  SET LOCAL ROLE authenticated;
  PERFORM set_config('request.jwt.claim.sub',admin_a::text,true);
  INSERT INTO public.support_inquiries(user_id,message) VALUES (admin_a,'가 문의') RETURNING id INTO ticket_a;
  BEGIN
    INSERT INTO public.support_inquiries(user_id,message) VALUES (admin_b,'다른 사람 명의');
    RAISE EXCEPTION '다른 계정 명의의 문의가 접수됨';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;
  PERFORM set_config('request.jwt.claim.sub',coach_b::text,true);
  INSERT INTO public.support_inquiries(user_id,message) VALUES (coach_b,'나 문의') RETURNING id INTO ticket_b;
  IF (SELECT center_id FROM public.support_inquiries WHERE id=ticket_b) IS DISTINCT FROM b THEN
    RAISE EXCEPTION '트레이너의 접수 센터 불일치';
  END IF;
  UPDATE public.support_inquiries SET status='handled' WHERE id=ticket_b;
  IF FOUND THEN RAISE EXCEPTION '일반 트레이너가 본인 문의를 처리함'; END IF;

  PERFORM set_config('request.jwt.claim.sub',no_center::text,true);
  INSERT INTO public.support_inquiries(user_id,message) VALUES (no_center,'미배정 문의');
  IF EXISTS (SELECT 1 FROM public.support_inquiries) THEN
    RAISE EXCEPTION '미배정 관리자에게 문의 노출';
  END IF;
  UPDATE public.support_inquiries SET status='handled' WHERE id IN (ticket_a,ticket_b);
  IF FOUND THEN RAISE EXCEPTION '미배정 관리자의 처리 허용'; END IF;

  PERFORM set_config('request.jwt.claim.sub',admin_b::text,true);
  SELECT count(*) INTO pending FROM public.support_inquiries WHERE status='open';
  IF pending <> 1 OR EXISTS (SELECT 1 FROM public.support_inquiries WHERE id<>ticket_b) THEN
    RAISE EXCEPTION '나 센터의 목록 또는 미처리 건수 불일치';
  END IF;
  BEGIN
    UPDATE public.support_inquiries SET center_id=a WHERE id=ticket_b;
    RAISE EXCEPTION '접수 센터 변경 허용';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;
  UPDATE public.support_inquiries SET status='handled',handled_at='2000-01-01' WHERE id=ticket_b;
  IF NOT FOUND OR EXISTS (SELECT 1 FROM public.support_inquiries WHERE status='open')
     OR NOT EXISTS (SELECT 1 FROM public.support_inquiries WHERE id=ticket_b AND handled_at=now()) THEN
    RAISE EXCEPTION '처리 후 건수 또는 처리 시각 불일치';
  END IF;

  -- 같은 계정이 나 센터로 이동해도 가 센터에서 작성한 본인 문의를 관리자 권한으로 볼 수 없다.
  RESET ROLE;
  UPDATE public.admin_profiles SET center_id=b WHERE user_id=admin_a;
  SET LOCAL ROLE authenticated;
  PERFORM set_config('request.jwt.claim.sub',admin_a::text,true);
  IF EXISTS (SELECT 1 FROM public.support_inquiries WHERE id=ticket_a)
     OR NOT EXISTS (SELECT 1 FROM public.support_inquiries WHERE id=ticket_b) THEN
    RAISE EXCEPTION '관리 센터 이동 후 문의 범위 불일치';
  END IF;
  UPDATE public.support_inquiries SET status='handled' WHERE id=ticket_a;
  IF FOUND THEN RAISE EXCEPTION '이전 센터의 본인 문의 처리 허용'; END IF;

  RESET ROLE;
  UPDATE public.admin_profiles SET deleted_at=now() WHERE user_id=admin_b;
  SET LOCAL ROLE authenticated;
  PERFORM set_config('request.jwt.claim.sub',admin_b::text,true);
  IF EXISTS (SELECT 1 FROM public.support_inquiries WHERE id=ticket_b) THEN
    RAISE EXCEPTION '해제된 관리자가 센터 문의 열람';
  END IF;
END;
$$;
ROLLBACK;
