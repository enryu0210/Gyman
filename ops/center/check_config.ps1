# 가상 주소로 실행한다. 원격 관리자 요청은 이 프로세스에서 모의 응답으로만 처리한다.
$ErrorActionPreference='Stop'
$original = @{}
$simulation = @{}
$settings = @{
  GYMAN_CENTER_ORIGIN = 'https://center.example.com/'
  GYMAN_CENTER_URL = 'https://trialcenter.supabase.co'
  GYMAN_DEV_URL = 'https://trialdev.supabase.co'
  GYMAN_CENTER_PUBLIC_KEY = 'sb_publishable_sample'
  GYMAN_SMTP_HOST = 'smtp.example.com'
  GYMAN_SMTP_PORT = '587'
  GYMAN_SMTP_FROM = 'pilot@example.com'
  GYMAN_SMTP_USER = 'example'
  GYMAN_SMTP_PASSWORD = [guid]::NewGuid().ToString()
  SUPABASE_ACCESS_TOKEN = 'local-test-only'
}

function Test-GymanBlocked([scriptblock]$Action,[string]$Name) {
  try { & $Action | Out-Null } catch { return }
  throw "$Name 설정이 허용되었습니다."
}

function Invoke-RestMethod {
  param($Uri,$Headers,$MaximumRedirection,$Method,$ContentType,$Body)
  if ($Headers.Authorization -ne 'Bearer local-test-only' -or $MaximumRedirection -ne 0) {
    throw '관리 요청 설정 오류'
  }
  if ($Uri -eq 'https://api.supabase.com/v1/projects/trialcenter') {
    return @{id='trialcenter';name=$simulation.projectName}
  }
  if ($Uri -ne 'https://api.supabase.com/v1/projects/trialcenter/config/auth') { throw '잘못된 대상' }
  if ($Method -eq 'Patch') {
    $simulation.patched++
    $simulation.remote = $Body | ConvertFrom-Json
    return
  }
  return $simulation.remote
}

try {
  foreach ($key in $settings.Keys) {
    $original[$key]=[Environment]::GetEnvironmentVariable($key,'Process')
    [Environment]::SetEnvironmentVariable($key,$settings[$key],'Process')
  }
  $simulation.patched = 0
  $simulation.remote = @{site_url='http://localhost:3000'}
  $simulation.projectName = 'gyman-dev'
  $auth = Join-Path $PSScriptRoot 'configure_auth.ps1'
  $builder = Join-Path $PSScriptRoot '../../src/app/tool/build_web_beta.ps1'
  & $auth
  Test-GymanBlocked { & $auth -Apply } '개발 프로젝트 이름'
  $env:GYMAN_CENTER_URL = $env:GYMAN_DEV_URL
  Test-GymanBlocked { & $auth } '같은 인증 서버'
  Test-GymanBlocked { & $builder -Target Center } '같은 앱 서버'
  $env:GYMAN_CENTER_URL = $settings.GYMAN_CENTER_URL
  Test-GymanBlocked { & $builder -Target Rehearsal } '격리 환경 외부 주소'
  $env:GYMAN_CENTER_PUBLIC_KEY = 'sb_secret_invalid'
  Test-GymanBlocked { & $builder -Target Center } '관리자 키'
  $env:GYMAN_CENTER_ORIGIN = 'https://center.example.com/**'
  Test-GymanBlocked { & $auth } '와일드카드'
  $env:GYMAN_CENTER_ORIGIN = $settings.GYMAN_CENTER_ORIGIN
  $simulation.projectName = 'gyman-center'
  $simulation.remote.uri_allow_list = 'https://another.example.com/'
  Test-GymanBlocked { & $auth -Apply } '기존 복귀 주소 변경'
  $simulation.remote.uri_allow_list = ''
  $report = & $auth -Apply
  if ($simulation.patched -ne 1 -or $simulation.remote.mailer_autoconfirm -ne $false -or
      !$simulation.remote.mfa_totp_enroll_enabled -or !$simulation.remote.mfa_totp_verify_enabled -or
      $simulation.remote.site_url -ne $settings.GYMAN_CENTER_ORIGIN -or $simulation.remote.uri_allow_list -ne $simulation.remote.site_url -or
      $simulation.remote.smtp_pass -ne $settings.GYMAN_SMTP_PASSWORD -or "$report".Contains($settings.GYMAN_SMTP_PASSWORD)) {
    throw '인증 설정 요청 또는 비밀값 보호 실패'
  }
  Write-Output '운영 구성 모의 반영과 잘못된 설정 7가지 차단 통과'
} finally {
  foreach ($key in $original.Keys) { [Environment]::SetEnvironmentVariable($key,$original[$key],'Process') }
}
