-- 복원본은 격리한 채 검증한다. 탈퇴 및 AI 파기 내역이 남은 상태에서는 서비스 재개를 허용하지 않는다.
BEGIN READ ONLY;
DO $$
BEGIN
  -- 계정 연결 이력이 회원 명단으로 되돌아가거나 세션 검사가 사라진 복원본은 열지 않는다.
  IF EXISTS(SELECT FROM public.member_profiles WHERE invite_code IS NOT NULL)
    OR has_table_privilege('authenticated','private.member_invitations','SELECT,INSERT,UPDATE,DELETE')
    OR NOT EXISTS(SELECT FROM pg_policies WHERE schemaname='public' AND tablename='user_consents'
       AND policyname='center_live_session' AND permissive='RESTRICTIVE')
    THEN RAISE EXCEPTION '초대장 또는 세션 보호를 다시 확인하세요.'; END IF;
  IF EXISTS(SELECT FROM public.account_deletion_logs d WHERE
     EXISTS(SELECT FROM auth.users u WHERE u.id=d.deleted_user_id)
     OR EXISTS(SELECT FROM public.user_consents u WHERE u.user_id=d.deleted_user_id)
     OR EXISTS(SELECT FROM public.messages m WHERE d.deleted_user_id IN (m.sender_id,m.receiver_id))
     OR EXISTS(SELECT FROM public.member_profiles m WHERE m.user_id=d.deleted_user_id)
     OR EXISTS(SELECT FROM storage.objects o WHERE o.bucket_id='chat-images'
          AND split_part(o.name,'/',1)=d.deleted_user_id::text))
  THEN RAISE EXCEPTION '탈퇴 계정 또는 삭제 대상 자료가 남았습니다.'; END IF;
  IF EXISTS(SELECT FROM public.ai_call_logs l LEFT JOIN public.member_profiles m ON l.member_id=m.id
       WHERE l.created_at<=now()-interval '30 days' OR m.deleted_at IS NOT NULL)
    OR EXISTS(SELECT FROM public.outgoing_notifications n LEFT JOIN public.member_profiles m
       ON n.target_member_id=m.id WHERE n.ai_original_content IS NOT NULL
       AND (n.created_at<=now()-interval '30 days' OR m.deleted_at IS NOT NULL))
  THEN RAISE EXCEPTION '기한이 지났거나 탈퇴한 회원의 AI 자료가 남았습니다.'; END IF;
  IF (SELECT count(*) FROM pg_trigger WHERE tgname='staff_change' AND tgenabled='O')<>11
    OR NOT EXISTS(SELECT FROM pg_trigger WHERE tgrelid='auth.sessions'::regclass
      AND tgname='gyman_login_event' AND tgenabled='O')
    OR NOT EXISTS(SELECT FROM pg_trigger WHERE tgrelid='center_ops.staff_access'::regclass
      AND tgname='gyman_watch_activity' AND tgenabled='O')
    OR has_function_privilege('authenticated','center_ops.export_access(timestamptz)','EXECUTE')
    OR NOT EXISTS(SELECT FROM pg_trigger WHERE tgrelid='center_ops.staff_access'::regclass
      AND tgname='preserve_history' AND tgenabled='O')
    OR EXISTS(SELECT FROM pg_tables t WHERE
      ((t.schemaname='public' AND t.tablename<>'user_consents') OR
       (t.schemaname='storage' AND t.tablename='objects'))
      AND (NOT t.rowsecurity OR NOT EXISTS(SELECT FROM pg_policies p WHERE p.schemaname=t.schemaname
        AND p.tablename=t.tablename AND p.policyname='center_documents' AND p.permissive='RESTRICTIVE')
        OR NOT EXISTS(SELECT FROM pg_policies p WHERE p.schemaname=t.schemaname
        AND p.tablename=t.tablename AND p.policyname='gyman_verified_session' AND p.permissive='RESTRICTIVE')))
    OR EXISTS(SELECT FROM storage.buckets WHERE id IN ('chat-images','body-photos','class-videos') AND public)
    OR NOT EXISTS(SELECT FROM pg_db_role_setting,unnest(setconfig) option
      WHERE setrole='authenticator'::regrole AND option='pgrst.db_pre_request=center_ops.check_request')
  THEN RAISE EXCEPTION '업무 이력 또는 자료 보호 정책을 확인하세요.'; END IF;
END;
$$;
ROLLBACK;
