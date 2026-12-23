# 격리 서버의 가상 자료로만 진행한다. 운영 DB를 덮거나 시험 자료를 PC에 저장하지 않는다.
[CmdletBinding()]
param([Parameter(Mandatory)][string]$LocalProject,[string]$SupabaseCommand='supabase')
$ErrorActionPreference='Stop'
$project = (Resolve-Path -LiteralPath $LocalProject).ProviderPath
if (!(Select-String -LiteralPath "$project/supabase/config.toml" -Pattern '^project_id = "gyman-webcheck"$' -Quiet)) {
  throw '격리 프로젝트 확인 실패'
}
$local = & $SupabaseCommand status --workdir $project -o json 2>$null | ConvertFrom-Json
if ($local.API_URL -ne 'http://127.0.0.1:58321' -or !$local.SERVICE_ROLE_KEY) { throw '격리 API 확인 실패' }
$db = 'supabase_db_gyman-webcheck'
$tables = 'public.pt_contracts','public.sessions','public.session_records','center_ops.staff_access'
$commands = @('BEGIN;')
foreach ($table in $tables) {
  $copy = 'copy_' + $table.Split('.')[1]
  # pg_dump의 COPY 데이터만 복사한다. 외래 키와 운영 트리거는 임시 복원 표에 연결하지 않는다.
  $dump = docker exec $db pg_dump -U postgres -d postgres -t $table --data-only --no-owner --no-privileges
  if ($LASTEXITCODE -ne 0) { throw "$table 백업 실패" }
  $header = @($dump | Where-Object { $_.StartsWith("COPY $table (") })
  if ($header.Count -ne 1) { throw "$table 백업 구조 확인 필요" }
  $begin = [array]::IndexOf($dump,$header[0])
  $end = [array]::IndexOf($dump,'\.',$begin)
  if ($end -le ($begin+1)) { throw "$table 시험 데이터가 없습니다." }
  $commands += "CREATE TEMP TABLE $copy (LIKE $table) ON COMMIT DROP;"
  $commands += $header[0].Replace("COPY $table ","COPY $copy ")
  $commands += $dump[($begin+1)..$end]
  $commands += "DO @@ BEGIN IF EXISTS ((TABLE $copy EXCEPT ALL TABLE $table) UNION ALL (TABLE $table EXCEPT ALL TABLE $copy)) THEN RAISE EXCEPTION '복원 불일치'; END IF; END; @@;".Replace('@@','$$')
}
$commands += 'ROLLBACK;'
$result = $commands | docker exec -i $db psql -Xq -U postgres -v ON_ERROR_STOP=1 2>&1
if ($LASTEXITCODE -ne 0) {throw '임시 표 복원 및 원본 대조 실패'}
Write-Output '계약·수업·수업 기록·접근 이력의 임시 표 복원과 원본 대조 통과'

# DB 백업에는 파일 본문이 없다. 새 비공개 시험 버킷에서 원본 삭제 후 파일 복원도 별도로 검사한다.
$headers=@{apikey=$local.SERVICE_ROLE_KEY; Authorization="Bearer $($local.SERVICE_ROLE_KEY)"}
$store="$($local.API_URL)/storage/v1"
$bucket='restore-'+[guid]::NewGuid().ToString('N')
$object="$store/object/$bucket/clip.mp4"
$fixture=Join-Path $PSScriptRoot '../../src/app/test/fixtures/blue_2s.mp4'
$created=$false
try {
  $null=Invoke-RestMethod "$store/bucket" -Method Post -Headers $headers -ContentType 'application/json' -MaximumRedirection 0 -Body (@{id=$bucket;name=$bucket;public=$false}|ConvertTo-Json)
  $created=$true
  $null=Invoke-RestMethod $object -Method Post -Headers $headers -MaximumRedirection 0 -ContentType 'video/mp4' -InFile $fixture
  $bytes=(Invoke-WebRequest $object -Headers $headers -MaximumRedirection 0).Content
  $null=Invoke-RestMethod $object -Method Delete -Headers $headers -MaximumRedirection 0
  $missing=Invoke-WebRequest $object -Headers $headers -SkipHttpErrorCheck -MaximumRedirection 0
  if ($missing.StatusCode -notin 400,404) {throw '파일 삭제 확인 실패'}
  $null=Invoke-RestMethod $object -Method Post -Headers $headers -ContentType 'video/mp4' -MaximumRedirection 0 -Body $bytes
  $restored=(Invoke-WebRequest $object -Headers $headers -MaximumRedirection 0).Content
  if ([Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($restored)) -ne (Get-FileHash -LiteralPath $fixture).Hash) {
    throw '복구한 파일 불일치'
  }
  Write-Output '가상 영상 삭제 후 파일 복원과 원본 대조 통과'
} finally {
  if ($created) {
    $null=Invoke-RestMethod "$store/bucket/$bucket/empty" -Headers $headers -Method Post -MaximumRedirection 0
    $null=Invoke-RestMethod "$store/bucket/$bucket" -Headers $headers -Method Delete -MaximumRedirection 0
  }
}
