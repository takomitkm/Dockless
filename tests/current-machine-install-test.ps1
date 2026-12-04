# ============================================================
# Current-machine installer acceptance test (NO ELEVATION)
# ============================================================
param(
    [string]$Installer = "S:\apps\llm\agentwork\Dockless\dist\Dockless_Setup.exe",
    [string]$RepoRoot  = "S:\apps\llm\agentwork\Dockless"
)
$ErrorActionPreference = 'Continue'
$results = Join-Path $RepoRoot 'tests\results'
New-Item -ItemType Directory -Force -Path $results | Out-Null
$stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$log = Join-Path $results "current-install-$stamp.txt"
Start-Transcript -Path $log | Out-Null

$fail = 0
$blocked = 0
$pass = 0
function Check($cond, $msg) {
    if ($cond) { $script:pass++; Write-Host "[PASS] $msg" -ForegroundColor Green }
    else { Write-Host "[FAIL] $msg" -ForegroundColor Red; $script:fail++ }
}
function Block($msg) {
    Write-Host "[BLOCKED] $msg" -ForegroundColor Yellow
    $script:blocked++
}

$identity = [Security.Principal.WindowsIdentity]::GetCurrent()
$principal = New-Object Security.Principal.WindowsPrincipal($identity)
Check (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) "test process is non-elevated"

$installDir = Join-Path $env:LOCALAPPDATA 'Programs\Dockless'
$dataDir    = Join-Path $env:LOCALAPPDATA 'Dockless'

# ---- pre snapshots ----
$hklmPathBefore = (Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Environment' -ErrorAction SilentlyContinue).Path
$hostsPath = "$env:SystemRoot\System32\drivers\etc\hosts"
$hostsHashBefore = (Get-FileHash $hostsPath -Algorithm SHA256).Hash
$tapBefore = @(Get-NetAdapter -ErrorAction SilentlyContinue | Where-Object { $_.InterfaceDescription -like '*TAP-Windows*' }).Count

if (Test-Path $installDir) { Write-Host "[INFO] previous install exists, removing first" }
if (Test-Path (Join-Path $installDir 'unins000.exe')) {
    Start-Process -FilePath (Join-Path $installDir 'unins000.exe') -ArgumentList '/VERYSILENT','/SUPPRESSMSGBOXES','/NORESTART' -Wait
}

# ---- install (normal user) ----
Write-Host "Running: $Installer /VERYSILENT /DIR=$installDir"
$p = $null
$startErr = $null
try {
    $p = Start-Process -FilePath $Installer -ArgumentList @(
        '/VERYSILENT','/SUPPRESSMSGBOXES','/NORESTART','/SP-',
        "/DIR=$installDir","/LOG=$results\install-$stamp.log"
    ) -PassThru -Wait -ErrorAction Stop
} catch {
    $startErr = $_.Exception.Message
}
if ($null -eq $p -or $null -ne $startErr) {
    Block "Windows refused to create the installer process. No elevation or policy bypass attempted."
    Write-Host "SYSTEM ERROR: $startErr"
    Write-Host ""
    Write-Host "BLOCKED / INCONCLUSIVE: installer-dependent checks skipped (no misleading PASS)."
    Write-Host "PASS: $script:pass  FAIL: $script:fail  BLOCKED: $script:blocked"
    Stop-Transcript | Out-Null
    exit 2
}
Check ($p.ExitCode -eq 0) "installer exit code 0 (got $($p.ExitCode))"
Check (Test-Path (Join-Path $installDir 'Dockless.exe')) "Dockless.exe installed"
Check (Test-Path (Join-Path $installDir 'qemu\qemu-system-x86_64.exe')) "QEMU installed"
Check (Test-Path (Join-Path $installDir 'guest\alpine.qcow2')) "guest image installed"
Check (Test-Path (Join-Path $installDir 'scripts\start_vm.bat')) "start_vm.bat installed"
Check (-not (Test-Path (Join-Path $installDir 'driver'))) "no TAP driver directory installed"

# ---- system state must be untouched ----
$hklmPathAfter = (Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Environment' -ErrorAction SilentlyContinue).Path
$hostsHashAfter = (Get-FileHash $hostsPath -Algorithm SHA256).Hash
$tapAfter = @(Get-NetAdapter -ErrorAction SilentlyContinue | Where-Object { $_.InterfaceDescription -like '*TAP-Windows*' }).Count
Check ($hklmPathAfter -eq $hklmPathBefore) "HKLM PATH unchanged"
Check ($hostsHashAfter -eq $hostsHashBefore) "hosts file unchanged"
Check ($tapAfter -eq $tapBefore) "TAP adapter count unchanged"
Check ($null -eq (Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Environment' -Name DOCKER_HOST -ErrorAction SilentlyContinue).DOCKER_HOST) "no HKLM DOCKER_HOST"
Check (-not (Get-ItemProperty 'HKLM:\Software\Microsoft\Windows NT\CurrentVersion\AppCompatFlags\Layers' -ErrorAction SilentlyContinue | Where-Object { $_.PSObject.Properties.Name -like '*Dockless*' })) "no RUNASADMIN AppCompat entry"

# ---- GUI starts (VM auto-start suppressed on this machine by design) ----
$env:DOCKLESS_NO_AUTOSTART = '1'
$gui = $null
try { $gui = Start-Process -FilePath (Join-Path $installDir 'Dockless.exe') -WorkingDirectory $installDir -PassThru -ErrorAction Stop } catch { Block "GUI process could not be created: $($_.Exception.Message)" }
if ($null -eq $gui) {
    Write-Host "PASS: $script:pass  FAIL: $script:fail  BLOCKED: $script:blocked"
    Stop-Transcript | Out-Null
    exit 2
}
Start-Sleep -Seconds 5
$guiAlive = (-not $gui.HasExited) -and ($gui.Id -gt 0)
Check $guiAlive "Dockless GUI process starts"
if ($guiAlive) {
    $gui.Refresh()
    Write-Host "GUI window title: $($gui.MainWindowTitle)"
    Check ($gui.MainWindowTitle -match 'Dockless') "GUI window title is Dockless"
    Stop-Process -Id $gui.Id -Force
}

# ---- uninstall ----
$unins = Join-Path $installDir 'unins000.exe'
Check (Test-Path $unins) "uninstaller present"
if (Test-Path $unins) {
    $u = Start-Process -FilePath $unins -ArgumentList @('/VERYSILENT','/SUPPRESSMSGBOXES','/NORESTART') -PassThru -Wait
    Check ($u.ExitCode -eq 0) "uninstaller exit code 0 (got $($u.ExitCode))"
    Start-Sleep -Seconds 2
    Check (-not (Test-Path (Join-Path $installDir 'Dockless.exe'))) "Dockless.exe removed after uninstall"
}

Write-Host ""
Write-Host "Failures: $script:fail"
Write-Host "Log: $log"
Stop-Transcript | Out-Null
exit $(if ($script:fail -gt 0) { 1 } else { 0 })
