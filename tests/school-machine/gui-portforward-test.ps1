# GUI + PortForwarder smoke test (requires a running VM from run-d-to-h.ps1)
param([string]$RepoRoot = 'D:\yzd\dockless-test\Dockless', [string]$DataRoot = 'D:\yzd\dockless-test\dhrun')
$ErrorActionPreference = 'Continue'
$script:Fail = 0
function Check($c,$m){ if($c){Write-Host "[PASS] $m" -ForegroundColor Green}else{Write-Host "[FAIL] $m" -ForegroundColor Red;$script:Fail++} }
function Guest($cmd,[int]$t=60){
  $key = Join-Path $env:LOCALAPPDATA 'Dockless\sshkeys_vm'
if (-not (Test-Path $key)) { $key = Join-Path $RepoRoot 'app\resources\scripts\sshkeys_vm' }
  $bat = Join-Path $env:TEMP ("gpf-" + [guid]::NewGuid().ToString('N') + '.bat')
  Set-Content $bat -Value @('@echo off', ('ssh.exe -p 2222 -i "' + $key + '" -o StrictHostKeyChecking=no -o UserKnownHostsFile=NUL -o ConnectTimeout=8 -o BatchMode=yes root@127.0.0.1 "' + $cmd + '"')) -Encoding ASCII
  $out = Join-Path $env:TEMP ('gpf-' + [guid]::NewGuid().ToString('N') + '.out')
  $err = Join-Path $env:TEMP ('gpf-' + [guid]::NewGuid().ToString('N') + '.err')
  $p = Start-Process cmd.exe -ArgumentList '/c', $bat -WindowStyle Hidden -PassThru -RedirectStandardOutput $out -RedirectStandardError $err
  $p | Wait-Process -Timeout $t -ErrorAction SilentlyContinue
  if(-not $p.HasExited){ try{$p.Kill()}catch{}; return $null }
  $o = Get-Content $out -Raw -ErrorAction SilentlyContinue; $e = Get-Content $err -Raw -ErrorAction SilentlyContinue
  Remove-Item $bat,$out,$err -Force -ErrorAction SilentlyContinue
  if(-not $o){$o=''}; if(-not $e){$e=''}
  return @{Exit=$p.ExitCode; Out=$o; Err=$e}
}

$exe = Join-Path $RepoRoot 'build-out\Dockless.exe'
Check (Test-Path $exe) "Dockless.exe exists"
$env:DOCKLESS_DATA_DIR = $DataRoot
$env:DOCKLESS_NO_AUTOSTART = '0'
$gui = Start-Process -FilePath $exe -WorkingDirectory (Split-Path $exe) -PassThru
Start-Sleep -Seconds 6
Check (-not $gui.HasExited) "GUI process running"
if(-not $gui.HasExited){ $gui.Refresh(); Write-Host "window title: $($gui.MainWindowTitle)"; Check ($gui.MainWindowTitle -match 'Dockless') "GUI window title" }

# Wait for PortForwarder initial state file
$state = Join-Path $DataRoot 'data\state\portforward.json'
Start-Sleep -Seconds 5
Check (Test-Path $state) "portforward.json written by GUI"

# Create a container with a published port through the guest
$run = Guest "podman run -d --name gui-pf -p 18082:80 localhost/nginx-local:latest nginx -g 'daemon off;'"
Write-Host $run.Out; Write-Host $run.Err
Check ($run.Exit -eq 0) "container gui-pf started"
Start-Sleep -Seconds 8
$json = Get-Content $state -Raw -ErrorAction SilentlyContinue
Write-Host $json
Check ($json -match '18082') "PortForwarder added 18082"
$r = & curl.exe -sS --max-time 5 http://127.0.0.1:18082/ 2>&1
Check ($LASTEXITCODE -eq 0 -and ($r -join '' ) -match 'nginx|404') "18082 reachable via GUI reconciliation"

# Stop and remove -> rule should disappear
Guest 'podman rm -f gui-pf' | Out-Null
Start-Sleep -Seconds 8
$json2 = Get-Content $state -Raw -ErrorAction SilentlyContinue
Write-Host $json2
Check (-not ($json2 -match '18082')) "PortForwarder removed 18082"
$r2 = & curl.exe -sS --max-time 3 http://127.0.0.1:18082/ 2>&1
Check ($LASTEXITCODE -ne 0) "18082 no longer reachable"

if(-not $gui.HasExited){ Stop-Process -Id $gui.Id -Force }
Write-Host "GUI test failures: $script:Fail"
exit $(if($script:Fail -gt 0){1}else{0})
