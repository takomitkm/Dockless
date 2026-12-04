# ============================================================
# Dockless school-machine test runner
# ============================================================
# Runs the QEMU TCG + Alpine + Podman integration suite as the current
# (non-elevated) user. No admin, no TAP, no WSL dependency for the tests,
# no Hyper-V/WHPX.
#
# Usage:
#   pwsh -File tests/school-machine/run-tests.ps1
#   pwsh -File tests/school-machine/run-tests.ps1 -BuildImage
#   pwsh -File tests/school-machine/run-tests.ps1 -HostOnly
# ============================================================
param(
    [switch]$BuildImage,
    [switch]$HostOnly,
    [string]$QemuDir = '',
    [string]$RepoRoot = (Split-Path -Parent (Split-Path -Parent $PSScriptRoot)),
    [string]$DataRoot  = "$env:LOCALAPPDATA\Dockless"
)

$ErrorActionPreference = 'Continue'
$Results = Join-Path $RepoRoot 'tests\results'
New-Item -ItemType Directory -Force -Path $Results | Out-Null
$Stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$OutFile = Join-Path $Results "school-$Stamp.txt"
Start-Transcript -Path $OutFile | Out-Null

$script:Failures = 0

# Windows OpenSSH requires private key ACLs to be restricted to the current
# user. The installer/repo does not ship that ACL; apply it here (no admin).
$sshKey = Join-Path $RepoRoot 'app
esources\scripts\sshkeys_vm'
if (Test-Path $sshKey) {
    & icacls.exe $sshKey /inheritance:r /grant:r "$env:USERNAME:(F)" | Out-Null
}

function Write-Section($title) {
    Write-Host ""
    Write-Host "===== $title =====" -ForegroundColor Cyan
}

function Check($condition, $message) {
    if ($condition) {
        Write-Host "[PASS] $message" -ForegroundColor Green
    } else {
        Write-Host "[FAIL] $message" -ForegroundColor Red
        $script:Failures++
    }
}

function Host-Curl($url, $timeout = 10) {
    $out = & curl.exe -sS --max-time $timeout $url 2>&1
    return @{ Exit = $LASTEXITCODE; Body = ($out -join "`n") }
}

function Ssh-Guest($command) {
    $key = Join-Path $RepoRoot 'app\resources\scripts\sshkeys_vm'
    & ssh -p 2222 -i $key -o StrictHostKeyChecking=no -o UserKnownHostsFile=NUL `
        -o ConnectTimeout=5 -o BatchMode=yes root@127.0.0.1 $command 2>&1
    return $LASTEXITCODE
}

# ------------------------------------------------------------
# A. Environment
# ------------------------------------------------------------
Write-Section "A. Environment"
$os  = Get-CimInstance Win32_OperatingSystem
$cpu = Get-CimInstance Win32_Processor | Select-Object -First 1
if (-not $QemuDir) { $QemuDir = Join-Path $RepoRoot 'bin\qemu' }
$qemuExe = Join-Path $QemuDir 'qemu-system-x86_64.exe'
$qemuImg = Join-Path $QemuDir 'qemu-img.exe'

Write-Host "Windows : $($os.Caption) build $($os.BuildNumber)"
Write-Host "CPU     : $($cpu.Name)"
Write-Host "QEMU dir: $QemuDir"

Check (Test-Path $qemuExe) "QEMU found: $qemuExe"
Check (Test-Path $qemuImg) "qemu-img found: $qemuImg"
if (-not (Test-Path $qemuExe)) { Stop-Transcript | Out-Null; exit 1 }

$qemuVersion = (& $qemuExe --version) -join ' '
Write-Host "QEMU version: $qemuVersion"
Check ($qemuVersion -match 'QEMU emulator version') "QEMU version readable"
Write-Host "Virtualization firmware enabled: $($cpu.VirtualizationFirmwareEnabled) (TCG does not require it)"

if ($HostOnly) {
    & (Join-Path $PSScriptRoot 'verify-host-network.ps1') -RepoRoot $RepoRoot
    Write-Host ""
    Write-Host "Failures: $script:Failures"
    Stop-Transcript | Out-Null
    exit $(if ($script:Failures -gt 0) { 1 } else { 0 })
}

# ------------------------------------------------------------
# A2. Optional guest image build
# ------------------------------------------------------------
if ($BuildImage) {
    Write-Section "A2. Build Alpine + Podman guest image"
    & wsl -d Ubuntu -u root -- sh "$RepoRoot/guest/build-alpine-image.sh" "$RepoRoot/guest/alpine.qcow2"
    Check ($LASTEXITCODE -eq 0) "guest image build"
}

$image = Join-Path $RepoRoot 'guest\alpine.qcow2'
Check (Test-Path $image) "guest image exists: $image"
if (-not (Test-Path $image)) { Stop-Transcript | Out-Null; exit 1 }

# ------------------------------------------------------------
# B. Start the VM with explicit TCG and user-mode networking
# ------------------------------------------------------------
Write-Section "B. Start VM (TCG + user networking)"
$scripts = Join-Path $RepoRoot 'app\resources\scripts'
$startBat = Join-Path $scripts 'start_vm.bat'
$runtimeRoot = Join-Path $Results "runtime-$Stamp"
New-Item -ItemType Directory -Force -Path $runtimeRoot | Out-Null

$env:DOCKLESS_DATA_DIR = $runtimeRoot
$env:DOCKLESS_ACCEL = 'tcg'
$env:DOCKLESS_QMP_PORT = '4445'

# Stop any leftover QEMU from a previous failed run (only ours).
Get-Process qemu-system-x86_64 -ErrorAction SilentlyContinue | Where-Object {
    $_.Path -and $_.Path -like '*Dockless*'
} | Stop-Process -Force -ErrorAction SilentlyContinue

$qemuProc = Start-Process -FilePath 'cmd.exe' `
    -ArgumentList '/c', "$startBat 2G 2 16G tcg" `
    -WorkingDirectory $scripts -WindowStyle Hidden -PassThru
Write-Host "launcher PID: $($qemuProc.Id)"

Start-Sleep -Seconds 5
$cmdFile = Join-Path $runtimeRoot 'data\state\qemu.cmdline'
Check (Test-Path $cmdFile) "qemu.cmdline state file written"
if (Test-Path $cmdFile) {
    $cmdText = Get-Content $cmdFile -Raw
    Write-Host "QEMU command line:"
    Write-Host $cmdText
    Check ($cmdText -match '-accel\s+tcg') "accelerator is TCG"
    Check ($cmdText -notmatch '-accel\s+whpx') "WHPX is not used"
    Check ($cmdText -match 'hostfwd=tcp:127\.0\.0\.1:2375-:2375') "hostfwd 2375 present"
    Check ($cmdText -match 'hostfwd=tcp:127\.0\.0\.1:2222-:22') "hostfwd 2222 present"
}

Write-Host "Waiting for QEMU + Podman API under TCG (up to 240s)..."
$apiReady = $false
for ($i = 0; $i -lt 48; $i++) {
    Start-Sleep -Seconds 5
    $r = Host-Curl 'http://127.0.0.1:2375/_ping' 3
    if ($r.Exit -eq 0 -and $r.Body -match 'OK') { $apiReady = $true; break }
    Write-Host "  ... waiting ($(($i+1)*5)s)"
}
Check $apiReady "Podman API responds on http://127.0.0.1:2375/_ping"

Write-Section "C. Podman API compatibility (Windows host)"
$ping = Host-Curl 'http://127.0.0.1:2375/_ping'
Write-Host "GET /_ping -> $($ping.Body)"
$version = Host-Curl 'http://127.0.0.1:2375/v1.40/version'
Write-Host "GET /v1.40/version -> status exit $($version.Exit)"
Write-Host ($version.Body.Substring(0, [Math]::Min(500, $version.Body.Length)))
Check ($ping.Body -match 'OK') "_ping returns OK"
Check ($version.Exit -eq 0 -and $version.Body -match 'ApiVersion|Version') "version endpoint responds"
$info = Host-Curl 'http://127.0.0.1:2375/v1.40/info'
Check ($info.Exit -eq 0 -and $info.Body -match 'Containers|MemTotal') "info endpoint responds"


# ------------------------------------------------------------
# D-H. Delegated to the timeout-guarded suite
# ------------------------------------------------------------
Write-Section "D-H. Guest / Podman / port-forwarding suite"
& (Join-Path $PSScriptRoot 'run-d-to-h.ps1') -RepoRoot $RepoRoot
Check ($LASTEXITCODE -eq 0) "D-H suite passed"

Write-Host ""
Write-Host "Transcript: $OutFile"
Write-Host "Failures  : $script:Failures"
Stop-Transcript | Out-Null
exit $(if ($script:Failures -gt 0) { 1 } else { 0 })
