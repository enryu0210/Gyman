# 배포할 폴더는 매번 새로 만든다. 개발용 설정이나 직전 빌드 파일의 혼입을 막는다.
[CmdletBinding()]
param(
  [string]$BaseHref = '/Gyman/',
  [ValidateSet('Beta','Rehearsal','Center')][string]$Target = 'Beta'
)
$ErrorActionPreference = 'Stop'
if ($BaseHref -notmatch '^/(?:[A-Za-z0-9_-]+/)*$') { throw '기본 경로는 /로 시작하고 끝나야 합니다.' }
$root = git rev-parse --show-toplevel
if ($LASTEXITCODE -ne 0) { throw '저장소 위치 확인 실패' }
$app = Join-Path $root 'src/app'
$isCenter = $Target -ne 'Beta'
if ($isCenter) {
  # 센터용 웹은 별도 루트에만 배포한다. 설정 누락 시 개발 서버로 연결하지 않는다.
  $BaseHref = '/'
  $url = $env:GYMAN_CENTER_URL
  $key = $env:GYMAN_CENTER_PUBLIC_KEY
  if (!$url -or !$key) { throw '센터 웹 주소와 공개용 키가 필요합니다.' }
  if ($Target -eq 'Center') {
    if ($env:GYMAN_DEV_URL -cnotmatch '^https://[a-z0-9]+\.supabase\.co$' -or $env:GYMAN_DEV_URL -eq $url) {
      throw '개발 서버와 분리된 프로젝트를 지정하세요.'
    }
    # 프로젝트에 연결된 개발 주소와 외부에서 넘긴 개발 주소를 따로 대조한다.
    $linked = Join-Path $root 'src/supabase/.temp/project-ref'
    if (Test-Path -LiteralPath $linked) {
      $linkedRef = [IO.File]::ReadAllText($linked).Trim()
      if ("https://$linkedRef.supabase.co" -eq $url) { throw '기존 연결 프로젝트와 다른 센터 서버를 지정하세요.' }
    }
  }
} else {
  $settings = ConvertFrom-StringData -StringData ((Get-Content -LiteralPath "$app/.env" |
    Where-Object { $_ -match '^(SUPABASE_URL|SUPABASE_ANON_KEY)=' }) -join "`n")
  $url = $settings.SUPABASE_URL.TrimEnd('/')
  $key = $settings.SUPABASE_ANON_KEY
}
if ($Target -eq 'Rehearsal') {
  if ($url -cne 'http://127.0.0.1:58321') { throw '격리 서버 주소만 허용합니다.' }
} elseif ($url -cnotmatch '^https://[a-z0-9]+\.supabase\.co$') { throw '프로젝트 주소를 확인하세요.' }
# 공개용 키만 정적 웹 앱에 포함한다. 기존 JWT 키는 실제 역할과 프로젝트도 검사한다.
if ($key -notmatch '^sb_publishable_[A-Za-z0-9_-]+$') {
  $parts = $key.Split('.')
  if ($parts.Length -ne 3) { throw '공개용 키가 필요합니다.' }
  $payload = $parts[1].Replace('-', '+').Replace('_', '/')
  $payload += '=' * ((4 - $payload.Length % 4) % 4)
  $claims = [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($payload)) | ConvertFrom-Json
  if ($claims.role -ne 'anon' -or ($Target -ne 'Rehearsal' -and $url -ne "https://$($claims.ref).supabase.co")) { throw '프로젝트의 익명 키만 허용됩니다.' }
}
$stage = Join-Path ([IO.Path]::GetTempPath()) ('gyman-web-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path "$stage/tool" -Force | Out-Null
foreach ($entry in 'lib','assets','web','pubspec.yaml','pubspec.lock') {
  Copy-Item -LiteralPath "$app/$entry" -Destination $stage -Recurse
}
Copy-Item -LiteralPath "$app/tool/web_documents.dart" -Destination "$stage/tool"
# 임시 웹 사본에는 모바일 전용 환경 파일 자체가 필요 없다.
$manifest = Join-Path $stage 'pubspec.yaml'
[IO.File]::WriteAllText($manifest,([IO.File]::ReadAllText($manifest) -replace '(?m)^    - \.env\r?$',''))
Push-Location $stage
try {
  flutter pub get --enforce-lockfile
  if ($LASTEXITCODE -ne 0) { throw '잠금 파일과 의존성을 확인하세요.' }
  $profile = if ($isCenter) { 'GYMAN_CENTER_WEB=true' } else { 'GYMAN_WEB_BETA=true' }
  if ($isCenter) {
    foreach ($path in 'web/index.html','web/manifest.json') {
      $file = Join-Path $stage $path
      [IO.File]::WriteAllText($file,[IO.File]::ReadAllText($file).Replace('웹 베타','센터 전용 시험'))
    }
  }
  # 앱과 지정한 프로젝트에만 연결한다. Flutter는 로컬 CanvasKit과 작업 스레드를 사용한다.
  $socket = $url -replace '^https:', 'wss:' -replace '^http:', 'ws:'
  $policy = "default-src 'none'; base-uri 'self'; object-src 'none'; form-action 'none'; " +
    "script-src 'self' 'wasm-unsafe-eval'; worker-src 'self' blob:; style-src 'self' 'unsafe-inline'; " +
    "img-src 'self' data: blob: $url; font-src 'self' data:; manifest-src 'self'; " +
    "media-src 'self' blob: $url; connect-src 'self' blob: data: $url $socket"
  $index = Join-Path $stage 'web/index.html'
  $html = [IO.File]::ReadAllText($index)
  if (!$html.Contains('<head>')) { throw '웹 보안 정책을 넣을 위치를 확인하세요.' }
  $meta = '<meta http-equiv="Content-Security-Policy" content="' + $policy + '">'
  [IO.File]::WriteAllText($index,$html.Replace('<head>',"<head>`n  $meta"))
  flutter build web --release --no-pub --no-web-resources-cdn --base-href $BaseHref `
    "--dart-define=$profile" "--dart-define=SUPABASE_URL=$url" "--dart-define=SUPABASE_ANON_KEY=$key"
  if ($LASTEXITCODE -ne 0) { throw '웹 빌드 실패' }
  # 검증용 모델은 로컬 리허설에만 넣는다. 외부 웹은 수동 장면 승인만 지원한다.
  if ($Target -eq 'Rehearsal' -and (Test-Path "$app/../../tools/pose_benchmark/assets/rtm-s.onnx")) {
    node "$app/../../tools/pose_benchmark/stage-review.mjs" "$stage/build/web"
    if ($LASTEXITCODE) { throw '자세 분석 파일 검증 실패' }
  }
  dart run "-D$profile" tool/web_documents.dart
  if ($LASTEXITCODE -ne 0) { throw '공개 문서 생성 실패' }
  & "$PSScriptRoot/check_web_assets.ps1" -WebRoot "$stage/build/web" -PublicKey $key
  if (![IO.File]::ReadAllText("$stage/build/web/index.html").Contains($policy)) {
    throw '웹 보안 정책이 빌드에서 누락됐습니다.'
  }
  $bundle = [IO.File]::ReadAllText("$stage/build/web/main.dart.js")
  if (!$bundle.Contains($url) -or !$bundle.Contains($key) -or $bundle -match 'sb_secret_|sbp_[a-f0-9]{40}') {
    throw '빌드 설정 검증 실패'
  }
  if ($isCenter) {
    $privacy = [IO.File]::ReadAllText("$stage/build/web/privacy.html")
    if (!$privacy.Contains('2026-12-24.center.3') -or $privacy.Contains('GitHub Pages')) {
      throw '센터용 문서와 앱의 환경이 일치하지 않습니다.'
    }
    Write-Output "센터 웹 출력 $stage/build/web"
  } else {
    Write-Output "웹 베타 출력 $stage/build/web"
  }
} finally {
  Pop-Location
}
