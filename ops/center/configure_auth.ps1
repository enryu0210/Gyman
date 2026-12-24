# 기본 실행은 설정 검증만 수행한다. 운영 프로젝트 생성·결제·소셜 제공자 계약은 수행하지 않는다.
[CmdletBinding(SupportsShouldProcess)]
param([switch]$Apply)
$ErrorActionPreference = 'Stop'

foreach ($name in 'GYMAN_CENTER_ORIGIN','GYMAN_CENTER_URL','GYMAN_DEV_URL',
    'GYMAN_SMTP_HOST','GYMAN_SMTP_PORT','GYMAN_SMTP_FROM','GYMAN_SMTP_USER','GYMAN_SMTP_PASSWORD') {
  $value = [Environment]::GetEnvironmentVariable($name)
  if ([string]::IsNullOrWhiteSpace($value) -or $value -match '[\r\n]') { throw "설정 오류 $name" }
}
$origin = $env:GYMAN_CENTER_ORIGIN
if ($origin -cnotmatch '^https://([a-z0-9-]+\.)+[a-z]{2,}/$' -or $origin -match '\.github\.io/') {
  throw '센터 웹 전용 HTTPS 루트 주소가 필요합니다.'
}
if ($env:GYMAN_DEV_URL -cnotmatch '^https://[a-z0-9]+\.supabase\.co$' -or
    $env:GYMAN_CENTER_URL -eq $env:GYMAN_DEV_URL -or
    $env:GYMAN_CENTER_URL -cnotmatch '^https://([a-z0-9]+)\.supabase\.co$') {
  throw '센터 프로젝트와 개발 프로젝트를 구분하세요.'
}
$ref = ([uri]$env:GYMAN_CENTER_URL).Host.Split('.')[0]
if ($env:GYMAN_SMTP_HOST -notmatch '^([a-z0-9-]+\.)+[a-z]{2,}$' -or
    $env:GYMAN_SMTP_PORT -notin '465','587' -or
    $env:GYMAN_SMTP_FROM -notmatch '^[A-Za-z0-9._+-]+@([a-z0-9-]+\.)+[a-z]{2,}$') {
  throw '발신 도메인과 SMTP 서버 설정을 확인하세요.'
}

# 같은 브라우저에서 로그인하고 돌아오도록 웹 한 주소만 허용한다. 개발 앱과 주소를 공유하지 않는다.
$config = @{
  site_url = $origin
  uri_allow_list = $origin
  mailer_autoconfirm = $false
  # 관리 계정의 첫 등록과 이후 인증을 모두 사용할 수 있어야 한다.
  mfa_totp_enroll_enabled = $true
  mfa_totp_verify_enabled = $true
  smtp_admin_email = $env:GYMAN_SMTP_FROM
  smtp_host = $env:GYMAN_SMTP_HOST
  smtp_port = $env:GYMAN_SMTP_PORT
  smtp_user = $env:GYMAN_SMTP_USER
  smtp_pass = $env:GYMAN_SMTP_PASSWORD
  smtp_sender_name = 'Gyman'
}
if (!$Apply) {
  Write-Output '인증 설정 검사 통과 · 웹 복귀 주소 1개 · 이메일 확인 필수 · 원격 변경 없음'
  return
}
if (!$env:SUPABASE_ACCESS_TOKEN -or $origin -match '\.(invalid|example|test)/$' -or
    $env:GYMAN_SMTP_HOST -match '\.(invalid|example|test)$' -or $env:GYMAN_SMTP_FROM -match '\.(invalid|example|test)$') {
  throw '운영 설정과 관리 권한을 확인하세요.'
}
if (!$PSCmdlet.ShouldProcess($ref,'센터 전용 인증 및 SMTP 설정 반영')) { return }
$headers = @{Authorization="Bearer $env:SUPABASE_ACCESS_TOKEN"}
$endpoint = "https://api.supabase.com/v1/projects/$ref"
try {
  $project = Invoke-RestMethod $endpoint -Headers $headers -MaximumRedirection 0
  if ($project.id -ne $ref -or $project.name -notmatch '^gyman-center(-[a-z0-9]+)*$') {
    throw '대상 확인 실패'
  }
  $auth = "$endpoint/config/auth"
  $before = Invoke-RestMethod $auth -Headers $headers -MaximumRedirection 0
  # 이미 다른 복귀 주소나 발신 서비스를 쓰는 프로젝트는 자동으로 바꾸지 않는다.
  if (($before.uri_allow_list -and $before.uri_allow_list -ne $origin) -or
      ($before.smtp_host -and $before.smtp_host -ne $config.smtp_host) -or
      ($before.site_url -and $before.site_url -notin $origin,'http://localhost:3000','http://localhost:3000/')) {
    throw '기존 인증 설정 확인 필요'
  }
  $null = Invoke-RestMethod $auth -Method Patch -Headers $headers -MaximumRedirection 0 -ContentType 'application/json' -Body ($config | ConvertTo-Json)
  $verified = Invoke-RestMethod $auth -Headers $headers -MaximumRedirection 0
  foreach ($key in 'site_url','uri_allow_list','mailer_autoconfirm','mfa_totp_enroll_enabled','mfa_totp_verify_enabled','smtp_host','smtp_port','smtp_admin_email') {
    if ($null -eq $verified.$key -or $verified.$key -ne $config[$key]) { throw '적용 결과 불일치' }
  }
  Write-Output '센터 인증 설정 조회 대조 통과 · 허가된 수신 주소로 실수신 시험은 별도 진행'
} catch {
  # 공급자의 응답에 키나 메일 주소가 포함될 수 있다.
  throw '운영 프로젝트 이름, 기존 설정, 권한과 반영 여부를 관리 화면에서 확인하세요. 자동 재시도하지 않습니다.'
}
