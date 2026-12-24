# 시험용 키와 인증서는 이번 실행에만 쓰고 운영체제 신뢰 저장소는 건드리지 않는다.
[CmdletBinding()]
param([Parameter(Mandatory)][string]$Project)
$ErrorActionPreference='Stop'
if ($Project -notmatch '^gyman-[a-f0-9]{32}$') { throw '전용 시험 프로젝트 이름이 필요합니다.' }
$base = @('compose','-p',$Project,'-f',"$PSScriptRoot/compose.yaml",'-f',"$PSScriptRoot/compose.tls.yaml")
$folder = Join-Path ([IO.Path]::GetTempPath()) ('gyman-cert-'+[guid]::NewGuid().ToString('N'))
$previous = $env:GYMAN_TLS_DIR
$key = [Security.Cryptography.RSA]::Create(2048)
$created = $false
try {
  $request = [Security.Cryptography.X509Certificates.CertificateRequest]::new('CN=127.0.0.1',$key,
    [Security.Cryptography.HashAlgorithmName]::SHA256,[Security.Cryptography.RSASignaturePadding]::Pkcs1)
  $names = [Security.Cryptography.X509Certificates.SubjectAlternativeNameBuilder]::new()
  $names.AddIpAddress([Net.IPAddress]::Loopback)
  $request.CertificateExtensions.Add($names.Build())
  $cert = $request.CreateSelfSigned([DateTimeOffset]::UtcNow.AddMinutes(-1),[DateTimeOffset]::UtcNow.AddHours(1))
  $null = New-Item -ItemType Directory -Path $folder
  $env:GYMAN_TLS_DIR=$folder
  [IO.File]::WriteAllText("$folder/cert.pem",$cert.ExportCertificatePem())
  [IO.File]::WriteAllText("$folder/key.pem",$key.ExportPkcs8PrivateKeyPem())
  $created=$true
  docker @base up -d --no-deps edge
  if ($LASTEXITCODE) {throw 'HTTPS 앞단 실행 실패'}
  node "$PSScriptRoot/check_tls.cjs"
  if ($LASTEXITCODE) {throw 'HTTPS 접속 또는 문서 대조 실패'}
} finally {
  if ($created) {
    docker @base rm --stop --force edge | Out-Null
    $stopped = $LASTEXITCODE -eq 0
  }
  $env:GYMAN_TLS_DIR=$previous
  if ($cert) { $cert.Dispose() }
  $key.Dispose()
  if (Test-Path -LiteralPath $folder) {
    foreach ($file in 'key.pem','cert.pem') {
      if (Test-Path -LiteralPath "$folder/$file") {Remove-Item -LiteralPath "$folder/$file"}
    }
    [IO.Directory]::Delete($folder)
  }
  if ($created -and !$stopped) { throw '시험용 HTTPS 앞단 종료 확인 필요' }
}
