# Docker Desktop에서 일반 브리지의 기본 바인딩 설정이 무시되는 경우가 있어
# 시험 서비스는 내부망에 두고 별도 컨테이너 하나에만 루프백 포트를 명시한다.
function New-GymanLoopback {
  $name='supabase_network_gyman-webcheck'
  $network=docker network create --internal --driver bridge $name
  if ($LASTEXITCODE) {throw '전용 격리망 생성 실패'}
  $proxy=$null
  try {
    $proxy=docker run --rm -d --network bridge --read-only --tmpfs /tmp --security-opt no-new-privileges:true `
      --publish 127.0.0.1:58321:58321 --publish 127.0.0.1:58324:58324 --publish 127.0.0.1:28322:28322 `
      --mount "type=bind,src=$PSScriptRoot/loopback.conf,dst=/etc/nginx/nginx.conf,readonly" `
      --entrypoint nginx nginx:alpine -g 'daemon off;'
    if ($LASTEXITCODE) {throw '루프백 연결 시작 실패'}
    docker network connect $network $proxy
    if ($LASTEXITCODE) {throw '전용망 연결 실패'}
    $bindings=@(docker port $proxy)
    if ($bindings.Count -ne 3 -or $bindings -notmatch ' -> 127\.0\.0\.1:[0-9]+$') {throw '루프백 주소를 확인하세요.'}
    return @{Network=$network;Proxy=$proxy;Name=$name}
  } catch {
    if ($proxy) {docker stop $proxy | Out-Null}
    docker network rm $network | Out-Null
    throw
  }
}

function Test-GymanLoopback([hashtable]$Network) {
  $internal=docker network inspect --format '{{.Internal}}' $Network.Network
  if ($internal -ne 'true') {throw '내부 전용망이 아닙니다.'}
  foreach ($service in 'db','kong','inbucket','auth','rest','realtime','storage','edge_runtime') {
    $container="supabase_${service}_gyman-webcheck"
    $id=docker inspect --format '{{index .Config.Labels "com.supabase.cli.project"}}' $container
    $attached=docker inspect --format '{{(index .NetworkSettings.Networks "supabase_network_gyman-webcheck").NetworkID}}' $container
    if ($attached -ne $Network.Network) { throw "이번 격리망에 속하지 않은 서비스 $service" }
    $published=docker port $container
    if ($LASTEXITCODE -or $id -ne 'gyman-webcheck' -or $published) {throw "시험 서비스 바인딩 확인 필요 $service"}
  }
  Write-Output '서비스 8개 직접 공개 없음 · API, DB, 시험 메일함은 127.0.0.1 전용'
}

function Remove-GymanLoopback([hashtable]$Network) {
  docker stop $Network.Proxy | Out-Null
  if ($LASTEXITCODE) {throw '시험 연결 종료 실패'}
  if ((docker network ls --no-trunc --format '{{.ID}}') -contains $Network.Network) {
    docker network rm $Network.Network | Out-Null
    if ($LASTEXITCODE) {throw '격리망 정리 실패'}
  }
}
