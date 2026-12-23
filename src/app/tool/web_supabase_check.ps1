# 실행 중인 격리 서버에서만 테스트한다. 외부 서버 주소나 관리자 키는 브라우저로 넘기지 않는다.
param(
  [Parameter(Mandatory)] [string] $LocalProject,
  [string] $SupabaseCommand = 'supabase',
  [switch] $CenterMode,
  [switch] $PrepareFunctionsOnly
)
$ErrorActionPreference = 'Stop'
$project = (Resolve-Path -LiteralPath $LocalProject).ProviderPath
$config = Join-Path $project 'supabase/config.toml'
if (!(Select-String -LiteralPath $config -Pattern '^project_id = "gyman-webcheck"$' -Quiet)) {
  throw 'gyman-webcheck 테스트 프로젝트에서만 실행할 수 있습니다.'
}
# 모델 대역은 이 격리 프로젝트의 별도 함수에서만 사용한다. 배포용 함수는 수정하지 않는다.
$backend = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '../../supabase')).ProviderPath
# 실제 배포 구조와 같은 경로로 공통 호출 코드를 복사한다.
$shared = Join-Path $project 'supabase/functions/_shared'
New-Item -ItemType Directory -Path $shared -Force | Out-Null
Copy-Item -LiteralPath "$backend/functions/_shared/gemini.ts","$backend/functions/_shared/ai_quota.ts" -Destination $shared -Force
function Install-LocalModel([string]$FunctionName, [string]$Route, [string]$Helper) {
  $mock = Join-Path $project "supabase/functions/$Route"
  New-Item -ItemType Directory -Path $mock -Force | Out-Null
  # 격리 런타임은 환경 변수 쓰기를 허용하지 않는다. 테스트 사본에서만 키 조회를 고정값으로 바꾼다.
  $source = Join-Path $backend "functions/$FunctionName"
  $handler = [IO.File]::ReadAllText("$source/index.ts")
  $lookup = 'Deno.env.get("LLM_API_KEY")'
  if (!$handler.Contains($lookup)) { throw '테스트용 모델 설정을 확인해 주세요.' }
  [IO.File]::WriteAllText("$mock/handler.ts",$handler.Replace($lookup, '"local-test-only"'))
  if ($Helper) { Copy-Item -LiteralPath "$source/$Helper" -Destination $mock -Force }
  Copy-Item -LiteralPath "$backend/tests/web_gemini_model.ts" -Destination $mock -Force
  [IO.File]::WriteAllText("$mock/index.ts",'import "./web_gemini_model.ts"; import "./handler.ts";')
}
Install-LocalModel 'generate-memo-draft' 'web-memo-check' 'condition_text.ts'
# 실제 앱 저장소가 호출하는 경로를 그대로 두어 함수 오류와 반환값 처리까지 확인한다.
Install-LocalModel 'generate-message-draft' 'generate-message-draft'
Install-LocalModel 'generate-renewal-pitch' 'generate-renewal-pitch'
Install-LocalModel 'generate-coaching-draft' 'generate-coaching-draft' 'coaching_guide.ts'

# 로컬 서버는 시작 시점의 함수 목록을 등록한다. 처음 실행할 때는 시작 전에 준비한다.
if ($PrepareFunctionsOnly) { return }
$local = & $SupabaseCommand status --workdir $project --output json | ConvertFrom-Json
if ($local.API_URL -ne 'http://127.0.0.1:58321' -or !$local.ANON_KEY) {
  throw '로컬 Supabase 주소와 익명 키를 확인해 주세요.'
}

# 이전 테스트가 중간에 실패했더라도 새 계정과 새 센터를 사용해 결과를 분리한다.
$runId = [guid]::NewGuid().ToString('N').Substring(0,12)
$password = [guid]::NewGuid().ToString('N') + 'Aa2!'
function Invoke-GymanLocalSql([string]$Sql) {
  $Sql | docker exec -i supabase_db_gyman-webcheck psql -X -q -v ON_ERROR_STOP=1 -U postgres
  if ($LASTEXITCODE -ne 0) { throw '로컬 테스트 DB 검증 실패' }
}

foreach ($role in 'coach','other','operator','successor') {
  $email = "gyman-$runId-$role@example.com"
  $user = Invoke-RestMethod -Method Post -Uri "$($local.API_URL)/auth/v1/signup" `
    -Headers @{apikey=$local.ANON_KEY} -ContentType 'application/json' `
    -Body (@{email=$email; password=$password} | ConvertTo-Json)
  $id = [guid]$user.user.id
  # 기존 센터와 소속은 같지만 관리자 권한이 없는 새 담당자로 인수인계를 검증한다.
  if ($role -eq 'successor') {
    Invoke-GymanLocalSql @"
      INSERT INTO public.trainer_profiles(user_id,center_id,name)
      VALUES ('$id','$homeCenter','새 담당자');
"@
    continue
  }
  # 이 계정은 격리 서버에만 만든다. 센터 또는 트레이너 권한을 함께 부여하지 않는다.
  if ($role -eq 'operator') {
    Invoke-GymanLocalSql @"
      INSERT INTO public.admin_profiles (user_id,name,is_service_operator)
      VALUES ('$id','테스트 운영자',true);
"@
    continue
  }
  $center = [guid]::NewGuid()
  if ($role -eq 'coach') { $homeCenter = $center }
  Invoke-GymanLocalSql @"
    BEGIN;
    INSERT INTO public.centers(id,name) VALUES ('$center','웹 검증 $role');
    INSERT INTO public.admin_profiles(user_id,center_id,name) VALUES ('$id','$center','관리자');
    INSERT INTO public.trainer_profiles(user_id,center_id,name) VALUES ('$id','$center','트레이너');
    INSERT INTO public.member_profiles(name,center_id,created_by_trainer_id)
    VALUES ('이전 회원','$center','$id');
    COMMIT;
"@
}

# 외부 메일을 보내지 않고 로컬 인증 서버가 발급한 일회용 확인 정보만 브라우저에 넘긴다.
# 가입과 복구 계정을 분리하여 가입 승인 전에 복구가 먼저 승인되는 경우를 피한다.
function New-LocalVerification([string]$Kind) {
  $params=@{type=$Kind;email="gyman-$runId-$Kind@example.com";password=$password}
  $headers=@{apikey=$local.SERVICE_ROLE_KEY;Authorization="Bearer $($local.SERVICE_ROLE_KEY)"}
  if ($Kind -eq 'recovery') {
    $null=Invoke-RestMethod -Method Post -Uri "$($local.API_URL)/auth/v1/admin/users" -Headers $headers `
      -ContentType 'application/json' -Body (@{email=$params.email;password=$password;email_confirm=$true}|ConvertTo-Json)
  }
  $issued=Invoke-RestMethod -Method Post -Uri "$($local.API_URL)/auth/v1/admin/generate_link" -Headers $headers `
    -ContentType 'application/json' -Body ($params|ConvertTo-Json)
  if (!$issued.hashed_token) {throw '로컬 인증 링크 생성 실패'}
  return $issued.hashed_token
}
$signup=New-LocalVerification 'signup'
$recovery=New-LocalVerification 'recovery'

# 가상 회원 시나리오를 한 번에 실행하기 위해 격리 서버의 분당 한도만 임시로 늘린다.
# 실제 분당 5회와 하루 20회 경계는 별도 SQL 테스트에서 원래 설정으로 검증한다.
Invoke-GymanLocalSql "TRUNCATE private.ai_attempts, private.ai_request_guard, private.ai_phrases;
  UPDATE private.ai_budget SET blocked_until=NULL, minute_limit=20;"
try {
# 브라우저에는 공개용 로컬 키와 이번에 발급한 일회용 가상 계정 정보만 필요하다.
$clip = [Convert]::ToBase64String([IO.File]::ReadAllBytes((Join-Path $PSScriptRoot '../test/fixtures/blue_2s.mp4')))
flutter test --no-pub --platform chrome --reporter expanded test/web_supabase.dart `
  "--dart-define=GYMAN_CENTER_WEB=$($CenterMode.IsPresent.ToString().ToLowerInvariant())" "--dart-define=BLUE_CLIP=$clip" "--dart-define=LOCAL_ANON_KEY=$($local.ANON_KEY)" `
  "--dart-define=LOCAL_REGISTRATION=$signup" "--dart-define=LOCAL_RECOVERY=$recovery" `
  "--dart-define=LOCAL_PASSWORD=$password" "--dart-define=LOCAL_RUN=$runId"
if ($LASTEXITCODE -ne 0) { throw '웹 통합 테스트 실패' }
} finally {
  Invoke-GymanLocalSql "UPDATE private.ai_budget SET minute_limit=5, blocked_until=NULL;"
}

# RLS로 가려져 빈 목록이 되는 경우와 실제 삭제를 구분하기 위해 관리자 권한으로 대조한다.
Invoke-GymanLocalSql @"
DO `$`$
DECLARE
  old_id uuid;
BEGIN
  IF EXISTS (SELECT 1 FROM private.ai_request_guard g JOIN public.member_profiles m ON m.id=g.member_id
      WHERE m.deleted_at IS NOT NULL)
    OR EXISTS (SELECT 1 FROM public.outgoing_notifications n JOIN auth.users t ON t.id=n.trainer_id
      WHERE t.email='gyman-$runId-coach@example.com' AND NOT n.ai_generated AND n.ai_original_content IS NOT NULL)
    THEN RAISE EXCEPTION '탈퇴 후 중복 방지 서명 또는 기본 문구의 AI 원본이 남음'; END IF;
  -- 호출에 성공한 네 종류 모두 동일한 모델로 기록해야 잘못된 개별 설정을 발견할 수 있다.
  IF (SELECT count(DISTINCT l.function_name) FROM public.ai_call_logs l
      JOIN auth.users t ON t.id=l.trainer_id
      WHERE t.email='gyman-$runId-coach@example.com' AND l.status='success'
        AND l.model='gemini-helium' AND l.function_name IN (
          'generate-message-draft','generate-memo-draft','generate-renewal-pitch','generate-coaching-draft'
        )) <> 4 THEN RAISE EXCEPTION 'AI 모델 또는 호출 기록 불일치'; END IF;
  -- 일반 사용자에게 숨겨진 열도 실제로 비었는지 확인한다. 다른 회원의 새 원본은 유지돼야 한다.
  IF EXISTS (SELECT 1 FROM public.outgoing_notifications WHERE ai_prompt_snapshot IS NOT NULL)
    OR NOT EXISTS (SELECT 1 FROM public.outgoing_notifications n
      JOIN auth.users t ON t.id=n.trainer_id
      WHERE t.email='gyman-$runId-coach@example.com' AND n.ai_generated AND n.ai_original_content IS NOT NULL)
    THEN RAISE EXCEPTION '입력 원문이 남거나 최근 초안 원본까지 삭제됨'; END IF;
  IF EXISTS (SELECT 1 FROM public.ai_call_logs l JOIN public.member_profiles m ON m.id=l.member_id
      WHERE m.deleted_at IS NOT NULL AND m.user_id IS NULL)
    OR EXISTS (SELECT 1 FROM public.outgoing_notifications n JOIN public.member_profiles m ON m.id=n.target_member_id
      WHERE m.deleted_at IS NOT NULL AND m.user_id IS NULL AND n.ai_original_content IS NOT NULL)
    THEN RAISE EXCEPTION '탈퇴한 회원의 AI 원본 또는 호출 이력이 남음'; END IF;
  SELECT deleted_user_id INTO STRICT old_id FROM public.account_deletion_logs
    WHERE reason='web-$runId' AND role='member';
  IF EXISTS (SELECT 1 FROM auth.users WHERE id=old_id OR email='gyman-$runId-one@example.com')
    OR EXISTS (SELECT 1 FROM storage.objects WHERE bucket_id='chat-images' AND name LIKE old_id::text || '/%')
    OR EXISTS (SELECT 1 FROM public.messages WHERE old_id IN (sender_id,receiver_id))
    OR EXISTS (SELECT 1 FROM public.user_consents WHERE user_id=old_id)
    OR EXISTS (SELECT 1 FROM public.self_workout_logs w JOIN public.member_profiles m ON m.id=w.member_id
                JOIN auth.users t ON t.id=m.created_by_trainer_id WHERE t.email='gyman-$runId-coach@example.com')
  THEN RAISE EXCEPTION '탈퇴한 계정 또는 회원 작성 자료가 남아 있습니다.'; END IF;
END;
`$`$;
"@
Write-Output '웹 통합 테스트 및 탈퇴 후 서버 데이터 검증 통과'
