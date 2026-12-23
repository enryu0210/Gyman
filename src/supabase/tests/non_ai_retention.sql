-- 읽기 전용 사전 집계. 식별자, 파일 경로, 대화와 건강정보 원문은 반환하지 않는다.
-- 인계 전후를 구분하기 위해 계약의 현재 담당자가 아닌 수업 당시 진행자를 사용한다.
WITH today AS (
  SELECT (now() AT TIME ZONE 'Asia/Seoul')::date AS day
), lessons AS (
  SELECT s.id,c.member_id,s.recorded_by_trainer_id AS coach,(s.scheduled_at AT TIME ZONE 'UTC')::date AS taught_on
  FROM public.sessions s JOIN public.pt_contracts c ON c.id=s.contract_id WHERE s.status='done'
), last_lesson AS (
  SELECT member_id,coach,max(taught_on) AS last_on FROM lessons GROUP BY member_id,coach
), records(kind,member_id,coach) AS (
  SELECT '수업 기록',l.member_id,l.coach FROM public.session_records r JOIN lessons l ON l.id=r.session_id
  UNION ALL SELECT '체형 분석',member_id,recorded_by FROM public.body_assessments
  UNION ALL SELECT '영상',member_id,uploaded_by FROM public.class_videos
  UNION ALL SELECT '측정값',member_id,recorded_by FROM public.body_measurements
  UNION ALL SELECT '메모',member_id,trainer_id FROM public.member_notes
  UNION ALL SELECT '체형 특이사항',member_id,recorded_by FROM public.member_conditions
), deadlines(kind,until_day) AS (
  SELECT r.kind,l.last_on+interval '3 years'
    FROM records r LEFT JOIN last_lesson l ON l.member_id=r.member_id AND l.coach=r.coach
  UNION ALL SELECT '계약',end_date+interval '5 years' FROM public.pt_contracts
  UNION ALL SELECT '문의',(handled_at AT TIME ZONE 'Asia/Seoul')+interval '3 years' FROM public.support_inquiries
  UNION ALL SELECT '탈퇴 기록',(created_at AT TIME ZONE 'Asia/Seoul')+interval '3 years' FROM public.account_deletion_logs
), buckets AS (
  SELECT o.bucket_id,
    CASE o.bucket_id
      WHEN 'chat-images' THEN NOT EXISTS(SELECT 1 FROM public.messages m WHERE m.image_path=o.name)
      WHEN 'class-videos' THEN NOT EXISTS(SELECT 1 FROM public.class_videos v WHERE v.storage_path=o.name)
      WHEN 'body-photos' THEN NOT EXISTS(
        SELECT 1 FROM public.body_assessments a, LATERAL jsonb_each_text(
          CASE WHEN jsonb_typeof(a.photos)='object' THEN a.photos ELSE '{}'::jsonb END
        ) p WHERE p.value=o.name)
    END AS detached,
    o.bucket_id='chat-images' AND EXISTS(SELECT 1 FROM public.trainer_profiles t
      WHERE t.user_id::text=split_part(o.name,'/',1)) AS from_coach
  FROM storage.objects o WHERE o.bucket_id IN ('chat-images','class-videos','body-photos')
)
SELECT kind,count(*) AS total,count(*) FILTER(WHERE until_day<day) AS past_due,
       count(*) FILTER(WHERE until_day IS NULL) AS unknown_start, NULL::bigint AS detached
FROM deadlines CROSS JOIN today GROUP BY kind
UNION ALL SELECT bucket_id,count(*),NULL,NULL,count(*) FILTER(WHERE detached) FROM buckets GROUP BY bucket_id
UNION ALL SELECT '트레이너 채팅 첨부',count(*),NULL,NULL,count(*) FILTER(WHERE detached) FROM buckets WHERE from_coach
UNION ALL SELECT '완료 수업과 미연결된 기록',count(*),NULL,NULL,NULL FROM public.session_records r
  WHERE NOT EXISTS(SELECT 1 FROM lessons l WHERE l.id=r.session_id)
UNION ALL SELECT '인증 감사 이벤트 전체',count(*),count(*) FILTER(WHERE created_at<now()-interval '3 months'),NULL,NULL
  FROM auth.audit_log_entries
UNION ALL SELECT '탈퇴 후 남은 운동일지',count(*),NULL,NULL,NULL FROM public.self_workout_logs w
  JOIN public.member_profiles m ON w.member_id=m.id WHERE m.user_id IS NULL AND m.deleted_at IS NOT NULL
UNION ALL SELECT '탈퇴 후 남은 대화',count(*),NULL,NULL,NULL FROM public.messages m WHERE EXISTS (
  SELECT 1 FROM public.account_deletion_logs d WHERE d.deleted_user_id IN (m.sender_id,m.receiver_id))
ORDER BY kind;
