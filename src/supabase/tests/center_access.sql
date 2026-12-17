-- 격리 DB 전용. 센터를 공유하지 않는 두 관리자와 운영자를 각각 로그인시켜 검증한다.
BEGIN;
DO $$
DECLARE
  a uuid := gen_random_uuid();
  b uuid := gen_random_uuid();
  coach uuid := gen_random_uuid();
  other_coach uuid := gen_random_uuid();
  manager uuid := gen_random_uuid();
  operator_id uuid := gen_random_uuid();
  customer uuid := gen_random_uuid();
  guest uuid := gen_random_uuid();
  profile uuid := gen_random_uuid();
  other_profile uuid := gen_random_uuid();
  request_id uuid := gen_random_uuid();
  past_id uuid := gen_random_uuid();
  affected integer;
BEGIN
  INSERT INTO auth.users(id) VALUES (coach),(other_coach),(manager),(operator_id),(customer),(guest);
  INSERT INTO public.centers(id,name) VALUES (a,'가'),(b,'나');
  INSERT INTO public.trainer_profiles(user_id,center_id,name) VALUES (coach,a,'가'),(other_coach,b,'나');
  INSERT INTO public.admin_profiles(user_id,center_id,name,is_service_operator)
    VALUES (coach,a,'겸직',false),(manager,b,'센터장',false),(operator_id,NULL,'운영',true);
  INSERT INTO public.member_profiles(id,user_id,name,created_by_trainer_id,center_id)
    VALUES (profile,customer,'가 회원',coach,a),(other_profile,NULL,'나 회원',other_coach,b);
  INSERT INTO public.pt_contracts(trainer_id,member_id,total_sessions,start_date,price)
    VALUES (coach,profile,10,current_date,100),(other_coach,other_profile,10,current_date,200);
  INSERT INTO public.member_notes(member_id,trainer_id,content) VALUES (profile,coach,'담당자만');
  INSERT INTO public.support_inquiries(id,user_id,message) VALUES (past_id,customer,'기존 문의');
  INSERT INTO public.account_deletion_logs(reason) VALUES ('비공개');
  SET LOCAL ROLE authenticated;
  PERFORM set_config('request.jwt.claim.sub',customer::text,true);
  INSERT INTO public.support_inquiries(user_id,role,message) VALUES (customer,'admin','센터 문의')
    RETURNING id INTO request_id;
  IF NOT EXISTS (SELECT 1 FROM public.support_inquiries WHERE id=request_id AND center_id=a AND role='member') THEN
    RAISE EXCEPTION '소속 또는 역할 판정 오류';
  END IF;
  IF EXISTS (SELECT 1 FROM public.member_notes) THEN RAISE EXCEPTION '회원에게 전용 메모 노출'; END IF;
  BEGIN
    UPDATE public.member_profiles SET center_id=b WHERE id=profile;
    RAISE EXCEPTION '회원 소속 변경 허용';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;
  BEGIN
    INSERT INTO public.support_inquiries(user_id,center_id,message) VALUES (customer,b,'다른 센터');
    RAISE EXCEPTION '고객이 문의 센터를 지정함';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;

  PERFORM set_config('request.jwt.claim.sub',guest::text,true);
  INSERT INTO public.support_inquiries(user_id,message) VALUES (guest,'미연결 문의');
  PERFORM set_config('request.jwt.claim.sub',manager::text,true);
  IF EXISTS (SELECT 1 FROM public.support_inquiries)
     OR EXISTS (SELECT 1 FROM public.member_notes)
     OR EXISTS (SELECT 1 FROM public.account_deletion_logs)
     OR EXISTS (SELECT 1 FROM public.centers WHERE id=a)
     OR (SELECT sum(price) FROM public.v_admin_contract_overview) IS DISTINCT FROM 200::bigint
  THEN RAISE EXCEPTION '다른 센터의 자료가 보이거나 집계가 다릅니다.'; END IF;
  UPDATE public.support_inquiries SET status='handled' WHERE id=request_id;
  GET DIAGNOSTICS affected = ROW_COUNT;
  IF affected <> 0 THEN RAISE EXCEPTION '타 센터 문의 변경'; END IF;
  BEGIN
    UPDATE public.admin_profiles SET is_service_operator=true WHERE user_id=manager;
    RAISE EXCEPTION '운영자 자가 지정';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;

  PERFORM set_config('request.jwt.claim.sub',coach::text,true);
  IF (SELECT count(*) FROM public.support_inquiries) <> 1
     OR (SELECT count(*) FROM public.member_notes) <> 1
     OR (SELECT sum(price) FROM public.v_admin_contract_overview) IS DISTINCT FROM 100::bigint
  THEN RAISE EXCEPTION '겸직 트레이너 범위 오류'; END IF;
  BEGIN
    INSERT INTO public.pt_contracts(trainer_id,member_id,total_sessions,start_date)
      VALUES (coach,other_profile,10,current_date);
    RAISE EXCEPTION '다른 센터와 계약 허용';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;
  BEGIN
    UPDATE public.support_inquiries SET message='수정' WHERE id=request_id;
    RAISE EXCEPTION '본문 수정 허용';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;
  UPDATE public.support_inquiries SET status='handled' WHERE id=request_id;
  IF NOT EXISTS (SELECT 1 FROM public.support_inquiries WHERE id=request_id AND handled_at=now()) THEN
    RAISE EXCEPTION '처리 시각 누락';
  END IF;
  UPDATE public.support_inquiries SET status='handled' WHERE id=request_id;
  IF FOUND THEN RAISE EXCEPTION '중복 처리'; END IF;

  PERFORM set_config('request.jwt.claim.sub',operator_id::text,true);
  IF (SELECT count(*) FROM public.support_inquiries WHERE user_id IN (customer,guest)) <> 3
     OR NOT EXISTS (SELECT 1 FROM public.account_deletion_logs)
     OR EXISTS (SELECT 1 FROM public.v_admin_contract_overview)
     OR EXISTS (SELECT 1 FROM public.member_notes)
  THEN RAISE EXCEPTION '운영 권한이 센터 자료까지 확장되었거나 누락됨'; END IF;
  UPDATE public.support_inquiries SET status='handled' WHERE id=past_id;
  IF NOT FOUND THEN RAISE EXCEPTION '기존 문의 처리 불가'; END IF;
  RESET ROLE;
  UPDATE public.admin_profiles SET deleted_at=now() WHERE user_id=operator_id;
  SET LOCAL ROLE authenticated;
  IF EXISTS (SELECT 1 FROM public.support_inquiries) OR EXISTS (SELECT 1 FROM public.account_deletion_logs)
  THEN RAISE EXCEPTION '해제한 권한 유지'; END IF;
END;
$$;
ROLLBACK;
