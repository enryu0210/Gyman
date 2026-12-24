# 빈 Supabase의 초기 설치용 psql 입력만 생성한다. DB 연결과 적용은 호출자가 분리한다.
[CmdletBinding()]
param([switch]$BaseOnly,[switch]$BeforeSessionChecks)
$ErrorActionPreference = 'Stop'
$root = git rev-parse --show-toplevel
if ($LASTEXITCODE -ne 0) { throw '저장소 위치 확인 실패' }
$source = Join-Path $root 'src/supabase'
$files = Get-ChildItem -LiteralPath "$source/migrations" -File -Filter '*.sql' |
  Where-Object { $_.Name -ne '0012_seed_dev.sql' } | Sort-Object Name
# 다음 변경이 생기면 현재 정책과의 호환성 검토 없이 자동으로 대상에 추가하지 않는다.
$expected = (1..82 | Where-Object { $_ -ne 12 }) -join ','
$found = ($files | ForEach-Object { [int]$_.Name.Substring(0,4) }) -join ','
if ($found -ne $expected) { throw '검토한 0001~0082 사이의 스키마와 일치하지 않습니다.' }
Write-Output '\set ON_ERROR_STOP on'
Write-Output 'DO $$'
Write-Output "BEGIN
  IF to_regclass('public.centers') IS NOT NULL OR EXISTS (SELECT FROM auth.users)
    OR EXISTS(SELECT FROM pg_tables WHERE schemaname='public')
    OR to_regnamespace('center_ops') IS NOT NULL THEN
    RAISE EXCEPTION '빈 프로젝트에서만 설치할 수 있습니다.';
  END IF;
END;"
Write-Output '$$;'
Write-Output "CREATE EXTENSION IF NOT EXISTS pg_cron;
-- 기존 스키마가 기대하는 앱 역할을 먼저 정의한 뒤, 각 변경에서 세부 권한을 제한한다.
ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public
  GRANT SELECT, INSERT, UPDATE, DELETE ON TABLES TO authenticated, service_role;
ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public
  GRANT USAGE, SELECT ON SEQUENCES TO authenticated, service_role;"
# 로그인 전 단위 시험은 가상 역할만 쓰므로 실제 인증 세션을 요구하는 단계 직전에 실행한다.
if ($BeforeSessionChecks -and !$BaseOnly) { throw '시험용 기본 설치에서만 단계를 분리할 수 있습니다.' }
foreach ($file in $files) {
  if ($BeforeSessionChecks -and [int]$file.Name.Substring(0,4) -ge 79) { break }
  Write-Output "\echo $($file.Name)"
  [IO.File]::ReadAllText($file.FullName)
}
if (!$BaseOnly) {
  [IO.File]::ReadAllText("$source/operations/center_access.sql")
  [IO.File]::ReadAllText("$source/operations/center_monitor.sql")
}
Write-Output "NOTIFY pgrst,'reload schema';"
