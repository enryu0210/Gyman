# 기존 프로젝트에 연결하지 않고 검증용 구성과 모의 AI 함수만 빈 임시 폴더에 준비한다.
$ErrorActionPreference = 'Stop'
$root = git rev-parse --show-toplevel
if ($LASTEXITCODE -ne 0) { throw '저장소 위치 확인 실패' }
$local = Join-Path ([IO.Path]::GetTempPath()) ('gyman-check-' + [guid]::NewGuid().ToString('N'))
$backend = Join-Path $local 'supabase'
New-Item -ItemType Directory -Path $backend | Out-Null
$config = [IO.File]::ReadAllText("$root/src/supabase/config.toml")
$config = $config.Replace('project_id = "gyman"','project_id = "gyman-webcheck"')
$config = $config.Replace('port = 5432','port = 5832').Replace('port = 58322','port = 28322')
$config = $config.Replace('127.0.0.1:3000','127.0.0.1:58300').Replace('file_size_limit = "50MiB"','file_size_limit = "250MiB"')
foreach ($expected in 'project_id = "gyman-webcheck"','port = 58321','port = 28322','port = 58324') {
  if (!$config.Contains($expected)) { throw '기본 설정이 바뀌었습니다. 격리 프로젝트 구성을 확인하세요.' }
}
if ($config -match '(?m)^\s*\[auth\.email\.smtp\]') { throw '격리 시험에서 외부 SMTP 설정을 사용할 수 없습니다.' }
[IO.File]::WriteAllText("$backend/config.toml",$config)
# 다른 기기의 로컬 비밀 설정이나 배포용 함수를 통째로 복사하지 않는다.
foreach ($route in 'delete-account','health') {
  New-Item -ItemType Directory -Path "$backend/functions/$route" -Force | Out-Null
  Copy-Item -LiteralPath "$root/src/supabase/functions/$route/index.ts" -Destination "$backend/functions/$route/"
}
& "$root/src/app/tool/web_supabase_check.ps1" -LocalProject $local -PrepareFunctionsOnly
# 메모는 web-memo-check 경로가 모의 함수다. 원래 이름으로 호출해도 외부로 나가지 않게 한다.
New-Item -ItemType Directory -Path "$backend/functions/generate-memo-draft" -Force | Out-Null
Copy-Item -Path "$backend/functions/web-memo-check/*" -Destination "$backend/functions/generate-memo-draft/" -Force
Write-Output $local
