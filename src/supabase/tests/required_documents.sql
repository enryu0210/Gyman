-- 기존 기록을 사용하지 않고, 역할과 동의 항목별 보존을 확인한다.
BEGIN;
DO $$
DECLARE
  account uuid:=gen_random_uuid();
  other uuid:=gen_random_uuid();
  saved_at timestamptz;
BEGIN
  INSERT INTO auth.users(id) VALUES(account),(other);
  INSERT INTO public.user_consents(user_id,terms_version,privacy_version,sensitive_withdrawn_at,sensitive_revision)
    VALUES(account,'old','old',now(),2);
  PERFORM set_config('request.jwt.claim.sub',account::text,true);
  SET LOCAL ROLE authenticated;
  BEGIN
    PERFORM public.accept_required_documents(other,'2026-12-17','2026-12-23.2',true,true);
    RAISE EXCEPTION '계정 전환 차단 실패';
  EXCEPTION WHEN insufficient_privilege THEN NULL; END;
  BEGIN
    PERFORM public.accept_required_documents(account,'2026-12-17','2026-12-23.2',true,false);
    RAISE EXCEPTION '한 항목만 동의할 수 없음';
  EXCEPTION WHEN SQLSTATE 'PT409' THEN NULL; END;
  BEGIN
    PERFORM public.accept_required_documents(account,'2026-12-17','2026-12-23',true,true);
    RAISE EXCEPTION '구버전 허용';
  EXCEPTION WHEN SQLSTATE 'PT409' THEN NULL; END;
  PERFORM public.accept_required_documents(account,'2026-12-17','2026-12-23.2',true,true);
  SELECT agreed_at INTO STRICT saved_at FROM public.user_consents WHERE user_id=account;
  PERFORM public.accept_required_documents(account,'2026-12-17','2026-12-23.2',true,true);
  IF NOT EXISTS(SELECT FROM public.user_consents WHERE user_id=account AND terms_version='2026-12-17'
      AND privacy_version='2026-12-23.2' AND agreed_at=saved_at AND sensitive_revision=2
      AND sensitive_withdrawn_at IS NOT NULL AND sensitive_version IS NULL) THEN
    RAISE EXCEPTION '기존 선택이 변경됨';
  END IF;
  RESET ROLE;
  IF (SELECT count(*) FROM private.document_acceptances WHERE user_id=account)<>2 THEN
    RAISE EXCEPTION '이전 동의 또는 새 동의 누락';
  END IF;
  DELETE FROM auth.users WHERE id=account;
  IF EXISTS(SELECT FROM private.document_acceptances WHERE user_id=account) THEN
    RAISE EXCEPTION '탈퇴자 동의 사본 잔존';
  END IF;
END $$;
ROLLBACK;
