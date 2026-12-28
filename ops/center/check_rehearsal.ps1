# 새 임시 프로젝트를 만들고, 이번 실행에서 시작한 격리 서비스만 종료한다.
[CmdletBinding()]
param([string]$SupabaseCommand = 'supabase', [switch]$PhotoGuideOnly)
$ErrorActionPreference = 'Stop'
$root = git rev-parse --show-toplevel
if ($LASTEXITCODE -ne 0) { throw '저장소 확인 실패' }
$cli = (Get-Command $SupabaseCommand -CommandType Application | Select-Object -First 1).Source
if (!$cli) { throw 'Supabase CLI를 확인하세요.' }
$utf8 = [Text.UTF8Encoding]::new($false)
$OutputEncoding = $utf8
[Console]::OutputEncoding = $utf8
$db = 'supabase_db_gyman-webcheck'
foreach ($resource in 'container','volume','network') {
  $existing = if ($resource -eq 'container') {
    docker ps -a --format '{{.Names}}'
  } else {
    docker $resource ls --format '{{.Name}}'
  }
  if ($LASTEXITCODE -ne 0 -or $existing -match 'gyman-webcheck') {
    throw 'Docker 실행 상태와 기존 gyman-webcheck 자원을 먼저 확인하세요.'
  }
}
node -e "require('playwright-core')"
if ($LASTEXITCODE -ne 0) { throw 'NODE_PATH의 playwright-core를 확인하세요.' }
& "$PSScriptRoot/check_config.ps1"
$local = & "$PSScriptRoot/new_rehearsal.ps1"
$compose = @('compose','-p',('gyman-' + [guid]::NewGuid().ToString('N')),'-f',"$PSScriptRoot/compose.yaml")
$previous = @{}
foreach ($name in 'GYMAN_WEB_ROOT','GYMAN_CENTER_URL','GYMAN_CENTER_PUBLIC_KEY','LOCAL_ANON_KEY') {
  $previous[$name] = [Environment]::GetEnvironmentVariable($name,'Process')
}

function Invoke-GymanRehearsalSql([string]$Sql) {
  $Sql | docker exec -i -e PGOPTIONS='-c client_min_messages=warning' $db psql -Xq -U postgres -v ON_ERROR_STOP=1 | Out-Null
  if ($LASTEXITCODE -ne 0) { throw '격리 DB 설치 또는 검사 실패' }
}

function Test-GymanBrowserIntegration {
  # 저장소에 기기별 환경 파일이나 브라우저용 엔진을 남기지 않는다.
  $app = Join-Path $local 'checks/app'
  New-Item -ItemType Directory $app -Force | Out-Null
  foreach ($item in 'pubspec.yaml','pubspec.lock','lib','test','web','tool','assets','analysis_options.yaml') {
    Copy-Item -LiteralPath "$root/src/app/$item" -Destination "$app/" -Recurse
  }
  $manifest = Join-Path $app 'pubspec.yaml'
  [IO.File]::WriteAllText($manifest,([IO.File]::ReadAllText($manifest) -replace '(?m)^    - \.env\r?$',''))
  $bin = Split-Path -Parent (Get-Command flutter).Source
  Copy-Item -LiteralPath "$bin/cache/flutter_web_sdk/canvaskit" -Destination "$app/test/" -Recurse
  Push-Location $app
  try {
    flutter pub get --enforce-lockfile | Out-Null
    if ($LASTEXITCODE -ne 0) { throw 'Flutter 의존성 준비 실패' }
    & "$root/src/app/tool/web_supabase_check.ps1" -CenterMode -LocalProject $local -SupabaseCommand $cli
    & ./tool/center_mail_check.ps1
  } finally { Pop-Location }
}

# CLI 버전에 따라 작업 경로 레이블이 빠진다. 새로 만든 내부망과 컨테이너 ID를 함께 대조한다.
. "$PSScriptRoot/rehearsal_network.ps1"
$network=$null
$databaseId=$null
$storageId=$null
$previous.COMPOSE_DISABLE_ENV_FILE=$env:COMPOSE_DISABLE_ENV_FILE
$env:COMPOSE_DISABLE_ENV_FILE='1'
$webStarted = $false
Push-Location $root
try {
  Write-Output '격리 서비스 시작'
  # 상태 출력에는 관리 키가 포함되므로 화면과 로그 파일로 보내지 않는다.
  $network=New-GymanLoopback
  & $cli start --workdir $local --network-id $network.Name --exclude studio,postgres-meta,imgproxy,logflare,vector,supavisor *> $null
  if ($LASTEXITCODE -ne 0) { throw '격리 서버를 시작하지 못했습니다. 포트와 Docker 상태를 확인하세요.' }
  # 주소 검사에서 중단돼도 이번에 만든 서버를 찾아 종료할 수 있도록 식별자를 먼저 보관한다.
  $databaseId=docker inspect --format '{{.Id}}' $db
  $storageId=docker inspect --format '{{.Id}}' supabase_storage_gyman-webcheck
  Test-GymanLoopback $network
  $state = & $cli status --workdir $local -o json 2>$null | ConvertFrom-Json
  # 시험용 함수의 공개 라이브러리 설치에만 외부 연결이 필요하다. 호스트 포트를 추가하지 않는다.
  docker network connect bridge supabase_edge_runtime_gyman-webcheck
  if ($LASTEXITCODE) {throw '함수 의존성 연결 실패'}
  Test-GymanLoopback $network
  if (!$databaseId -or !$storageId -or $state.API_URL -ne 'http://127.0.0.1:58321' -or !$state.ANON_KEY) {
    throw '이번에 생성한 격리 프로젝트가 아닙니다.'
  }
  Invoke-GymanRehearsalSql ((& "$PSScriptRoot/prepare_database.ps1" -BaseOnly -BeforeSessionChecks) -join [Environment]::NewLine)
  # 역할별 기본 정책은 추가 동의·세션 검사가 없는 단계에서도 자체적으로 안전해야 한다.
  $checks = Get-ChildItem -LiteralPath "$root/src/supabase/tests" -Filter '*.sql' -File | Sort-Object Name
  if (!$checks -or 'access_boundaries.sql' -notin $checks.Name) { throw '기본 권한 시험 누락' }
  $testBatch = foreach ($check in $checks) { [IO.File]::ReadAllText($check.FullName) }
  Invoke-GymanRehearsalSql ($testBatch -join [Environment]::NewLine)
  Write-Output "기본 정책과 데이터베이스 시험 $($checks.Count)개 통과"
  foreach ($step in 'migrations/0079_account_security.sql','migrations/0080_security_activity.sql',
      'migrations/0081_class_video_publications.sql','migrations/0082_body_photo_progress.sql',
      'operations/video_publication_check.sql',
      'operations/center_access.sql','operations/center_monitor.sql','operations/security_activity_check.sql') {
    Invoke-GymanRehearsalSql ([IO.File]::ReadAllText("$root/src/supabase/$step"))
  }
  Invoke-GymanRehearsalSql ([IO.File]::ReadAllText("$root/src/supabase/operations/center_access_check.sql"))
  # 보호 정책 누락은 긴 웹 시험에 들어가기 전에 발견하고, 자료가 쌓인 뒤에도 다시 대조한다.
  Invoke-GymanRehearsalSql ([IO.File]::ReadAllText("$root/src/supabase/operations/center_recovery_check.sql"))
  Write-Output '빈 서버 설치와 업무 권한 검사 통과'
  $env:GYMAN_CENTER_URL = $state.API_URL
  $env:GYMAN_CENTER_PUBLIC_KEY = $state.ANON_KEY
  $env:LOCAL_ANON_KEY = $state.ANON_KEY
  $build = & "$root/src/app/tool/build_web_beta.ps1" -Target Rehearsal | Select-Object -Last 1
  if ($build -notlike '센터 웹 출력 *') { throw '격리 빌드 출력 확인 실패' }
  $env:GYMAN_WEB_ROOT = $build -replace '^센터 웹 출력 ',''
  $webStarted = $true
  docker @compose up -d --wait
  if ($LASTEXITCODE -ne 0) { throw '격리 웹 시작 실패' }
  & "$PSScriptRoot/check_tls.ps1" -Project $compose[2]
  # 촬영 검증은 자체 가상 회원과 카메라를 사용하므로 다른 시험의 계정과 섞지 않는다.
  if ($PhotoGuideOnly) {
    node src/app/tool/live_photo_mobile.cjs
    if ($LASTEXITCODE) { throw '가상 카메라 촬영 검증 실패' }
    Write-Output '체형 사진 촬영 검증 통과'
    return
  }
  Test-GymanBrowserIntegration
  node "$PSScriptRoot/check_storage_audit.cjs" $network.Proxy --full
  if ($LASTEXITCODE) { throw '저장소 직접 요청 기록 확인 실패' }
  node --test "$PSScriptRoot/archive_health.test.cjs" "$PSScriptRoot/archive_notify.test.cjs"
  if ($LASTEXITCODE) { throw '별도 보관 장애 알림 확인 실패' }
  node src/app/tool/pilot_browser_check.cjs http://127.0.0.1:58300/
  if ($LASTEXITCODE -ne 0) { throw '측정표 검증 실패' }
  node src/app/tool/center_rehearsal.cjs
  if ($LASTEXITCODE -ne 0) { throw '가상 회원 검증 실패' }
  & "$PSScriptRoot/check_restore.ps1" -LocalProject $local -SupabaseCommand $cli
  Invoke-GymanRehearsalSql ([IO.File]::ReadAllText("$root/src/supabase/operations/center_review.sql"))
  Invoke-GymanRehearsalSql ([IO.File]::ReadAllText("$PSScriptRoot/archive_reader.sql"))
  node "$PSScriptRoot/check_access_archive.cjs" $databaseId
  if ($LASTEXITCODE) {throw '격리 접근 이력 보관 검증 실패'}
  # 원본 집계 후 DB 종료 전까지 5분 주기 정리가 실행되면 복원본만 행 수가 달라진다.
  # 이번에 생성하고 곧바로 폐기하는 격리 DB에서만 예약 쓰기를 멈춘다.
  if ((docker inspect --format '{{.Id}}' $db) -ne $databaseId) { throw '격리 DB 변경 감지' }
  Invoke-GymanRehearsalSql @'
SELECT cron.alter_job(jobid, active := false) FROM cron.job WHERE active;
DO $$
BEGIN
  IF EXISTS (SELECT FROM cron.job WHERE active)
    OR EXISTS (SELECT FROM cron.job_run_details WHERE status IN ('starting','connecting','sending','running'))
  THEN RAISE EXCEPTION '예약 쓰기가 끝나지 않았습니다.'; END IF;
END;
$$;
'@
  node "$PSScriptRoot/check_full_restore.cjs" $databaseId $storageId
  if ($LASTEXITCODE) {throw '격리 전체 복구 대조 실패'}
} finally {
  $clean = $true
  if ($webStarted) {
    docker @compose down
    if ($LASTEXITCODE -ne 0) { $clean = $false }
  }
  foreach ($name in $previous.Keys) {
    [Environment]::SetEnvironmentVariable($name,$previous[$name],'Process')
  }
  # 실행 중 실패해도 이전 실행이나 다른 작업자가 만든 DB에는 손대지 않는다.
  if ($network) {
    $owners=@(docker network inspect --format '{{range $id,$v := .Containers}}{{println $id}}{{end}}' $network.Network)
    if ($databaseId -and $storageId -and $databaseId -in $owners -and $storageId -in $owners) {
      & $cli stop --workdir $local --project-id gyman-webcheck --no-backup *> $null
      if ($LASTEXITCODE -ne 0) { $clean = $false }
    } else { $clean = $false }
    try { Remove-GymanLoopback $network } catch { $clean=$false }
  }
  Pop-Location
  if (!$clean) { Write-Warning "격리 서비스 종료 상태를 확인하세요. 임시 프로젝트 $local" }
}
if (!$clean) { throw '격리 서비스 정리 확인 필요' }
Write-Output '센터 리허설 통과 및 격리 서버 정리 완료'
