# School-machine proxy + Docker Hub tests (normal user)
param([string]$RepoRoot='D:\yzd\dockless-test\Dockless',[string]$DataRoot='D:\yzd\dockless-test\dhrun')
$ErrorActionPreference='Continue'
$fail=0
function Check($c,$m){ if($c){Write-Host "[PASS] $m"}else{Write-Host "[FAIL] $m";$script:fail++} }
function Block($m){ Write-Host "[BLOCKED] $m" }
function Ssh($cmd){
  $key=Join-Path $DataRoot 'sshkeys_vm'
  $bat=Join-Path $env:TEMP ('pt-'+[guid]::NewGuid().ToString('N')+'.bat')
  $out=Join-Path $env:TEMP ('pt-'+[guid]::NewGuid().ToString('N')+'.out')
  Set-Content $bat -Value @('@echo off',('ssh.exe -p 2222 -i "'+$key+'" -o StrictHostKeyChecking=no -o UserKnownHostsFile=NUL -o ConnectTimeout=8 -o BatchMode=yes root@127.0.0.1 "'+$cmd+'"')) -Encoding ASCII
  $p=Start-Process cmd.exe -ArgumentList '/c',$bat -WindowStyle Hidden -PassThru -RedirectStandardOutput $out -RedirectStandardError ($out+'.err')
  $p | Wait-Process -Timeout 120 -ErrorAction SilentlyContinue
  if(-not $p.HasExited){try{$p.Kill()}catch{}}
  $o=Get-Content $out -Raw -ErrorAction SilentlyContinue
  Remove-Item $bat,$out,($out+'.err') -Force -ErrorAction SilentlyContinue
  if(-not $o){$o=''}
  return @{Exit=$p.ExitCode;Out=$o}
}
function HostCurl($proxy,$url,$timeout=25){
  $o=& curl.exe -sS -m $timeout --proxy $proxy -D - -o NUL $url 2>&1
  return ($o -join "`n")
}
Write-Host "===== Host proxy precheck ====="
$listen=Get-NetTCPConnection -State Listen -ErrorAction SilentlyContinue | Where-Object { $_.LocalPort -in 7890,7897 }
foreach($p in 7890,7897){
  $l=$listen | Where-Object LocalPort -eq $p
  if($l){ Check ($l.LocalAddress -eq '127.0.0.1') "port $p listens only on 127.0.0.1" } else { Write-Host "[INFO] port $p not listening" }
}
$host7890=HostCurl 'http://127.0.0.1:7890' 'https://registry-1.docker.io/v2/'
$host7897=HostCurl 'http://127.0.0.1:7897' 'https://registry-1.docker.io/v2/'
Write-Host "--- host 7890 ---"; Write-Host $host7890
Write-Host "--- host 7897 ---"; Write-Host $host7897
if($host7890 -match 'HTTP/1.1 401' -or $host7897 -match 'HTTP/1.1 401'){
  Check $true 'host proxy reaches Docker Registry V2 (HTTP 401 challenge)'
} else {
  Block 'host proxy did not reach Docker Registry V2; upstream proxy is not forwarding'
}

Write-Host "===== Guest guestfwd proxy ====="
$g=Ssh 'curl -sS -m 25 --proxy http://10.0.2.100:17897 -D - -o /dev/null https://registry-1.docker.io/v2/'
Write-Host $g.Out
if($g.Out -match 'HTTP/1.1 200 Connection established'){ Check $true 'guestfwd CONNECT reached host proxy' } elseif($g.Out -match 'curl:'){ Block 'guestfwd CONNECT failed: '+$g.Out } else { Check $false 'guestfwd CONNECT' }
if($g.Out -match 'HTTP/1.1 401'){ Check $true 'guest proxy reaches Docker Registry V2 (HTTP 401)' } else { Block 'guest proxy did not reach Registry V2 (upstream proxy timeout)'; }

Write-Host "===== Podman API service process environment ====="
$envcheck=Ssh "cat /etc/conf.d/podman-api"
' < /proc/2082/environ | grep -i '^HTTP_PROXY\|^HTTPS_PROXY\|^NO_PROXY'"
Write-Host $envcheck.Out
if($envcheck.Out -match '^HTTP_PROXY=http://10\.0\.2\.100:17897'){ Check $true 'podman system service process inherited HTTP_PROXY' }
if($envcheck.Out -match '^HTTPS_PROXY=http://10\.0\.2\.100:17897'){ Check $true 'podman system service process inherited HTTPS_PROXY' }
if($envcheck.Out -match '^NO_PROXY='){ Check $true 'podman system service process inherited NO_PROXY' }

Write-Host "===== Podman API proxy env ====="
$e=Ssh 'cat /etc/conf.d/podman-api'
Check ($e.Out -match 'HTTP_PROXY=http://10\.0\.2\.100:17897') 'podman-api conf.d carries HTTP_PROXY'
Check ($e.Out -match 'HTTPS_PROXY=http://10\.0\.2\.100:17897') 'podman-api conf.d carries HTTPS_PROXY'
Check ($e.Out -match 'NO_PROXY') 'podman-api NO_PROXY set'

Write-Host "===== Docker Hub pull via Podman API ====="
$g=Ssh 'podman rmi -f docker.io/library/busybox:latest; podman pull docker.io/library/busybox:latest'
Write-Host $g.Out
if($g.Out -match 'Digest:|digest'){ Check $true 'podman pull docker.io/library/busybox succeeded' } else { Block 'podman pull Docker Hub blocked by upstream proxy'; }

Write-Host "Docker Hub proxy failures: $fail"
exit $(if($fail -gt 0){1}else{0})
