# 배포 직전 파일 목록부터 검사한다. 민감한 파일이나 일치한 문자열을 콘솔에 남기지 않는다.
[CmdletBinding()]
param(
  [Parameter(Mandatory)][string]$WebRoot,
  [Parameter(Mandatory)][string]$PublicKey
)
$ErrorActionPreference = 'Stop'
$files = @(Get-ChildItem -LiteralPath $WebRoot -File -Recurse -Force)
if (!$files.Count -or !($files.Name -contains 'main.dart.js')) {
  throw '완성된 웹 빌드 폴더를 확인하세요.'
}

# 확장자 차단이 필요한 파일은 내용을 읽기 전에 거절한다.
if ($files.Name -match '^\.env|\.(pem|pfx|p12|toml|key|sql|map|bak|log|keystore|jks)$') {
  throw '웹 출력 폴더에 배포하면 안 되는 설정 파일 또는 백업이 포함됐습니다.'
}
$patterns = @(
  'sb_secret_[A-Za-z0-9_-]{12,}', 'sbp_[a-z0-9]{30,}',
  '-----BEGIN [A-Z0-9 ]*PRIVATE KEY-----', 'AIza[0-9A-Za-z_-]{34,}',
  'gh[pousr]_[a-zA-Z0-9]{28,}', 'github_pat_[0-9A-Za-z_]{40,}',
  'eyJ[A-Za-z0-9_-]{10,}\.eyJ[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{16,}'
)
$marker = $patterns -join '|'
$textFiles = @($files | Where-Object { $_.Extension -in '.js','.mjs','.html','.json','.css','.txt','.xml','.svg' })
foreach ($file in $textFiles) {
  # 앞 단계에서 프로젝트와 종류를 확인한 공개 키 하나만 예외 처리한다.
  $content = [IO.File]::ReadAllText($file.FullName).Replace($PublicKey,'')
  if ($content -cmatch $marker) { throw '웹 산출물의 인증 정보 혼입 가능성이 있어 출력을 중단했습니다.' }
}
Write-Output "웹 파일 $($files.Count)개 및 텍스트 $($textFiles.Count)개 배포 전 검사 통과"
