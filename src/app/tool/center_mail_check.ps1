# 같은 격리 DB의 별도 인증 프로세스만 사용한다. 기존 브라우저 통합 시험은 자동 가입을 유지한다.
[CmdletBinding()]
param()
$ErrorActionPreference = 'Stop'
$auth = 'supabase_auth_gyman-webcheck'
$network = 'supabase_network_gyman-webcheck'
$state = docker inspect $auth | ConvertFrom-Json | Select-Object -First 1
if ($LASTEXITCODE -ne 0 -or !$state.State.Running -or !$state.NetworkSettings.Networks.$network) {
  throw 'gyman-webcheck 격리 서버를 먼저 시작하세요.'
}
$config = @{}
foreach ($line in $state.Config.Env) {
  $pair = $line -split '=',2
  if ($pair[0] -match '^(GOTRUE_|API_EXTERNAL_URL$)') { $config[$pair[0]] = $pair[1] }
}
# 로컬 메일함과 로컬 DB 이외의 주소에는 연결하지 않는다.
if ($config.GOTRUE_SMTP_HOST -ne 'supabase_inbucket_gyman-webcheck' -or
    $config.GOTRUE_SMTP_PORT -ne '1025' -or
    ([uri]$config.GOTRUE_DB_DATABASE_URL).Host -ne 'supabase_db_gyman-webcheck' -or
    $config.GOTRUE_SMTP_USER -or $config.GOTRUE_SMTP_PASS) {
  throw '로컬 메일함과 DB 설정을 확인하세요.'
}
$config.GOTRUE_MAILER_AUTOCONFIRM = 'false'
$config.GOTRUE_SITE_URL = 'http://127.0.0.1:58300/'
$config.GOTRUE_URI_ALLOW_LIST = $config.GOTRUE_SITE_URL
$config.API_EXTERNAL_URL = 'http://127.0.0.1:28399'
foreach ($type in 'CONFIRMATION','RECOVERY','INVITE','EMAIL_CHANGE') {
  $config["GOTRUE_MAILER_URLPATHS_$type"] = "$($config.API_EXTERNAL_URL)/verify"
}
$name = 'gyman-inbox-' + [guid]::NewGuid().ToString('N')
$original = @{}
$created = $false
Push-Location (Join-Path $PSScriptRoot '..')
try {
  # 키를 명령행 인수나 임시 파일에 남기지 않는다.
  $options = @()
  foreach ($key in $config.Keys) {
    $original[$key] = [Environment]::GetEnvironmentVariable($key,'Process')
    [Environment]::SetEnvironmentVariable($key,$config[$key],'Process')
    $options += @('--env',$key)
  }
  $container = docker run -d --rm --name $name --network name=bridge --network "name=$network" -p 127.0.0.1:28399:9999 @options $state.Image
  if ($LASTEXITCODE -ne 0 -or !$container) { throw '시험용 인증 서버를 시작하지 못했습니다.' }
  $created = $true
  foreach ($key in $original.Keys) { [Environment]::SetEnvironmentVariable($key,$original[$key],'Process') }
  $ready = $false
  for ($i=0; $i -lt 30; $i++) {
    try {
      $status = Invoke-RestMethod 'http://127.0.0.1:28399/settings' -TimeoutSec 2 -MaximumRedirection 0
      if ($status.mailer_autoconfirm -eq $false) { $ready = $true; break }
    } catch { Start-Sleep -Milliseconds 500 }
  }
  if (!$ready) { throw '인증 메일 필수 설정 확인 실패' }
  $result = flutter test --no-pub --reporter expanded --dart-define=GYMAN_CENTER_WEB=true test/mailbox_check.dart 2>&1
  if ($LASTEXITCODE -ne 0) { throw '가입 인증 또는 복구 시험 실패. 응답 원문과 링크는 표시하지 않습니다.' }
  Write-Output '격리 메일함 가입 확인, 비밀번호 복구와 새 비밀번호 로그인 통과'
} finally {
  foreach ($key in $original.Keys) { [Environment]::SetEnvironmentVariable($key,$original[$key],'Process') }
  if ($created) { docker stop $name | Out-Null }
  Pop-Location
}
