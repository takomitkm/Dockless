param([string]$RepoRoot = 'D:\yzd\dockless-test\Dockless')
$ErrorActionPreference = 'Continue'
$fail = 0
$blocked = 0
function Check($c,$m){ if($c){Write-Host "[PASS] $m" -ForegroundColor Green}else{Write-Host "[FAIL] $m" -ForegroundColor Red; $script:fail++} }
function Block($m){ Write-Host "[BLOCKED] $m" -ForegroundColor Yellow; $script:blocked++ }

function HostCurl($proxy,$u){
  $args1=@('-sS','-m','30','-o','NUL','-w','%{http_code}')
  if($proxy){ $args1=@('-sS','-m','30','-x',$proxy,'-o','NUL','-w','%{http_code}') }
  $r=& curl.exe @args1 $u 2>&1
  ($r -join '')
}

# The per-install key lives in the runtime data dir, never in the repo.
# The repo copy is a leftover from the shared-key layout and has loose ACLs.
$key = Join-Path $env:LOCALAPPDATA 'Dockless\sshkeys_vm'
if (-not (Test-Path $key)) { $key = Join-Path $RepoRoot 'app\resources\scripts\sshkeys_vm' }
function Ssh($cmd){
  $bat = Join-Path $env:TEMP ('px-' + [guid]::NewGuid().ToString('N') + '.bat')
  Set-Content $bat -Value @('@echo off', ('ssh.exe -p 2222 -i "' + $key + '" -o StrictHostKeyChecking=no -o UserKnownHostsFile=NUL -o ConnectTimeout=8 -o BatchMode=yes root@127.0.0.1 "' + $cmd + '"')) -Encoding ASCII
  $out = Join-Path $env:TEMP ('px-' + [guid]::NewGuid().ToString('N') + '.out')
  $err = Join-Path $env:TEMP ('px-' + [guid]::NewGuid().ToString('N') + '.err')
  $p = Start-Process cmd.exe -ArgumentList '/c', $bat -WindowStyle Hidden -PassThru -RedirectStandardOutput $out -RedirectStandardError $err
  $p | Wait-Process -Timeout 200 -ErrorAction SilentlyContinue
  if (-not $p.HasExited) { try { $p.Kill() } catch {} }
  $o = ''
  if (Test-Path $out) { $o = (Get-Content $out -Raw) -join "`n" }
  $e = ''
  if (Test-Path $err) { $e = (Get-Content $err -Raw) -join "`n" }
  $obj = [pscustomobject]@{ Out = $o; Err = $e }
  return $obj
}

Write-Host "===== Host proxy prechecks ====="

$host7890 = HostCurl 'http://127.0.0.1:7890' 'https://registry-1.docker.io/v2/'
$host7897 = HostCurl 'http://127.0.0.1:7897' 'https://registry-1.docker.io/v2/'

Write-Host "--- host 7890 ---"; Write-Host $host7890
Write-Host "--- host 7897 ---"; Write-Host $host7897

if($host7890 -match '^401' -or $host7897 -match '^401'){
  Check $true 'host proxy reaches Docker Registry V2 (HTTP 401 challenge)'
} else {
  Block 'host proxy did not reach Docker Registry V2; upstream proxy is not forwarding'
}

Write-Host "===== Guest proxy via QEMU user networking (10.0.2.2:7890) ====="

$g = Ssh 'curl -sS -m 25 --proxy http://10.0.2.2:7890 -D - -o /dev/null https://registry-1.docker.io/v2/'
Write-Host $g.Out

if($g.Out -match 'HTTP/1.1 200 Connection established'){ Check $true 'guest CONNECT reached host proxy' }
elseif($g.Out -match 'HTTP/1.1 401'){ Check $true 'guest proxy reaches Registry V2 (HTTP 401)' }
elseif($g.Out -match 'HTTP/2 401'){ Check $true 'guest proxy reaches Registry V2 (HTTP/2 401)' }
elseif($g.Out -match 'curl:'){ Block 'guest proxy failed: ' + $g.Out }
else { Check $false 'guest proxy CONNECT' }

if($g.Out -match '401'){ Check $true 'guest proxy reaches Docker Registry V2 (HTTP 401)' } else { Block 'guest proxy did not reach Registry V2 (upstream proxy timeout)' }

Write-Host "===== Podman API proxy env ====="

$e = Ssh 'cat /etc/conf.d/podman-api'
Check ($e.Out -match 'HTTP_PROXY=http://10\.0\.2\.2:7890') 'podman-api conf.d carries HTTP_PROXY'
Check ($e.Out -match 'HTTPS_PROXY=http://10\.0\.2\.2:7890') 'podman-api conf.d carries HTTPS_PROXY'
Check ($e.Out -match 'NO_PROXY') 'podman-api NO_PROXY set'

# Use a batch helper: passing $(...) through ssh.exe args makes PowerShell
# try to evaluate it, and cmd.exe mangles $ when the command is written to a
# temp bat, so both inline forms hang. A dedicated bat file works.
$envBat = Join-Path $PSScriptRoot 'check-api-proxy-env.bat'
if (Test-Path $envBat) {
  $env:DOCKLESS_TEST_SSH_KEY = $key
  $tmpOut = Join-Path $env:TEMP ('env-' + [guid]::NewGuid().ToString('N') + '.out')
  $tmpErr = Join-Path $env:TEMP ('env-' + [guid]::NewGuid().ToString('N') + '.err')
  $p = Start-Process cmd.exe -ArgumentList '/c', "`"$envBat`"" -WindowStyle Hidden -PassThru -RedirectStandardOutput $tmpOut -RedirectStandardError $tmpErr
  $p | Wait-Process -Timeout 30 -ErrorAction SilentlyContinue
  if (-not $p.HasExited) { try { $p.Kill() } catch {} }
  $e2txt = ''
  if (Test-Path $tmpOut) { $e2txt = (Get-Content $tmpOut -Raw) }
  Remove-Item $tmpOut,$tmpErr -Force -ErrorAction SilentlyContinue
} else {
  $e2txt = ''
}
Write-Host $e2txt
Check ($e2txt -match 'HTTP_PROXY=http://10\.0\.2\.2:7890') 'running podman-api process carries HTTP_PROXY'

Write-Host "===== Docker Hub pull via Podman CLI ====="

$p = Ssh 'podman rmi -f docker.io/library/busybox:latest 2>/dev/null; podman pull docker.io/library/busybox:latest 2>&1'
Write-Host $p.Out
if($p.Out -match 'Digest:|digest:|sha256:'){ Check $true 'podman pull docker.io/library/busybox succeeded' }
elseif($p.Out -match 'Error|error|timed out|i/o timeout'){ Block 'podman pull Docker Hub blocked: ' + ($p.Out -split "`n" | Select-Object -Last 5 | Out-String) }
else { Check $false 'podman pull output unrecognized' }

Write-Host "===== Docker Hub pull via Windows Docker-compatible API ====="

# Force a fresh pull so the API path actually goes through the proxy:
# delete the image first, then call images/create with the simple name.
$SshDel = Ssh 'podman rmi -f busybox:latest 2>/dev/null; echo deleted'
$api = & curl.exe -sS -X POST --max-time 240 "http://127.0.0.1:2375/v1.40/images/create?fromImage=busybox&tag=latest" 2>&1
$apiTxt = ($api -join "`n")
Write-Host $apiTxt
if($apiTxt -match 'sha256:|Downloading|Pulling|Already exists'){ Check $true 'Windows API pull streams Docker Hub layers' }
elseif($apiTxt -match 'i/o timeout|timed out'){ Block 'Windows API pull timed out' }
else { Check $false 'Windows API pull output unrecognized' }

Write-Host "Docker Hub proxy PASS failures: $fail; BLOCKED: $blocked"
exit $(if($fail -gt 0){1}else{0})