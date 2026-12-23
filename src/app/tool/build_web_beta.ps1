# 배포할 폴더는 매번 새로 만든다. 개발용 설정이나 직전 빌드 파일의 혼입을 막는다.
[CmdletBinding()]
param([string]$BaseHref = '/Gyman/')
$ErrorActionPreference = 'Stop'
if ($BaseHref -notmatch '^/(?:[A-Za-z0-9_-]+/)*$') { throw '기본 경로는 /로 시작하고 끝나야 합니다.' }
$root = git rev-parse --show-toplevel
if ($LASTEXITCODE -ne 0) { throw '저장소 위치 확인 실패' }
$app = Join-Path $root 'src/app'
$settings = ConvertFrom-StringData -StringData ((Get-Content -LiteralPath "$app/.env" |
  Where-Object { $_ -match '^(SUPABASE_URL|SUPABASE_ANON_KEY)=' }) -join "`n")
$url = $settings.SUPABASE_URL.TrimEnd('/')
$key = $settings.SUPABASE_ANON_KEY
if ($url -notmatch '^https://[a-z0-9]+\.supabase\.co$') { throw '웹 베타 프로젝트 주소를 확인하세요.' }
# 공개용 키만 정적 웹 앱에 포함한다. 기존 JWT 키는 실제 역할과 프로젝트도 검사한다.
if ($key -notmatch '^sb_publishable_[A-Za-z0-9_-]+$') {
  $parts = $key.Split('.')
  if ($parts.Length -ne 3) { throw '공개용 키가 필요합니다.' }
  $payload = $parts[1].Replace('-', '+').Replace('_', '/')
  $payload += '=' * ((4 - $payload.Length % 4) % 4)
  $claims = [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($payload)) | ConvertFrom-Json
  if ($claims.role -ne 'anon' -or $url -ne "https://$($claims.ref).supabase.co") { throw '프로젝트의 익명 키만 허용됩니다.' }
}
$stage = Join-Path ([IO.Path]::GetTempPath()) ('gyman-web-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path "$stage/tool" -Force | Out-Null
foreach ($entry in 'lib','assets','web','pubspec.yaml','pubspec.lock') {
  Copy-Item -LiteralPath "$app/$entry" -Destination $stage -Recurse
}
Copy-Item -LiteralPath "$app/tool/web_documents.dart" -Destination "$stage/tool"
[IO.File]::WriteAllText("$stage/.env",'')
Push-Location $stage
try {
  flutter pub get --enforce-lockfile
  if ($LASTEXITCODE -ne 0) { throw '잠금 파일과 의존성을 확인하세요.' }
  flutter build web --release --no-pub --no-web-resources-cdn --base-href $BaseHref `
    --dart-define=GYMAN_WEB_BETA=true "--dart-define=SUPABASE_URL=$url" "--dart-define=SUPABASE_ANON_KEY=$key"
  if ($LASTEXITCODE -ne 0) { throw '웹 빌드 실패' }
  dart run tool/web_documents.dart
  if ($LASTEXITCODE -ne 0) { throw '공개 문서 생성 실패' }
  if (Test-Path -LiteralPath 'build/web/assets/.env') {
    if ((Get-Item -LiteralPath 'build/web/assets/.env' -Force).Length -ne 0) { throw '설정 파일 혼입' }
    Remove-Item -LiteralPath 'build/web/assets/.env' -Force
  }
  $bundle = [IO.File]::ReadAllText("$stage/build/web/main.dart.js")
  if (!$bundle.Contains($url) -or !$bundle.Contains($key) -or $bundle -match 'sb_secret_|sbp_[a-f0-9]{40}') {
    throw '빌드 설정 검증 실패'
  }
  Write-Output "웹 베타 출력 $stage/build/web"
} finally {
  Pop-Location
}
