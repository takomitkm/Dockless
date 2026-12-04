# ============================================================
# Host-side assertions for the dockless no-admin architecture
# ============================================================
param(
    [string]$RepoRoot = (Split-Path -Parent (Split-Path -Parent $PSScriptRoot))
)
$ErrorActionPreference = 'Continue'
$script:Failures = 0

function Check($condition, $message) {
    if ($condition) { Write-Host "[PASS] $message" -ForegroundColor Green }
    else { Write-Host "[FAIL] $message" -ForegroundColor Red; $script:Failures++ }
}

Write-Host "== Host network / no-admin assertions =="

# 1. No TAP adapter from the old architecture.
# Pre-existing third-party TAP adapters (OpenVPN etc.) are not Dockless's
# concern; what matters is that Dockless did not install one. The old
# installer copied driver\* and ran devcon install tap0901. Check the
# installed tree instead of the whole machine.
$installDir = Join-Path $env:LOCALAPPDATA 'Programs\Dockless'
$docklessDriver = Join-Path $installDir 'driver'
Check (-not (Test-Path $docklessDriver)) "Dockless install contains no TAP driver directory"
$allTap = Get-NetAdapter -ErrorAction SilentlyContinue | Where-Object {
    $_.InterfaceDescription -like '*TAP-Windows*'
}
if ($allTap) { Write-Host "[INFO] pre-existing third-party TAP adapters: $($allTap.Name -join ', ')" }

# 2. No legacy 192.168.100.x address on any adapter.
$legacy = Get-NetIPAddress -ErrorAction SilentlyContinue | Where-Object {
    $_.IPAddress -like '192.168.100.*'
}
Check (-not $legacy) "no 192.168.100.0/24 legacy TAP address"

# 3. No HKLM DOCKER_HOST (the old installer wrote this).
$dockerHost = (Get-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Environment' -Name DOCKER_HOST -ErrorAction SilentlyContinue).DOCKER_HOST
Check ([string]::IsNullOrEmpty($dockerHost)) "HKLM DOCKER_HOST is not set"

# 4. No RUNASADMIN compatibility layer for Dockless.
$layers = Get-ItemProperty -Path 'HKLM:\Software\Microsoft\Windows NT\CurrentVersion\AppCompatFlags\Layers' -ErrorAction SilentlyContinue
$runAs = $false
if ($layers) {
    foreach ($p in $layers.PSObject.Properties) {
        if ($p.Name -like '*Dockless*' -and $p.Value -match 'RUNASADMIN') { $runAs = $true }
    }
}
Check (-not $runAs) "no RUNASADMIN entry for Dockless"

# 5. Hosts file does not contain the old TAP mapping.
$hosts = Get-Content "$env:SystemRoot\System32\drivers\etc\hosts" -ErrorAction SilentlyContinue
Check (-not ($hosts -match 'dockless\.local|192\.168\.100\.2')) "hosts file has no legacy dockless entry"

# 6. If the VM is running, hostfwd must listen on loopback only.
$listen = Get-NetTCPConnection -State Listen -ErrorAction SilentlyContinue | Where-Object { $_.LocalPort -in 2375, 2222 }
foreach ($l in $listen) {
    Write-Host "listener: $($l.LocalAddress):$($l.LocalPort)"
    Check ($l.LocalAddress -eq '127.0.0.1') "port $($l.LocalPort) is bound to 127.0.0.1 only"
}
if (-not $listen) {
    Write-Host "[INFO] no 2375/2222 listener (VM not running)"
}

# 7. Installer is per-user (static assertion on installer.iss).
$issRaw = Get-Content (Join-Path $RepoRoot 'installer.iss') -Raw
# Ignore comment lines so the explanatory header does not trip the checks.
$iss = (($issRaw -split "`n") | Where-Object { $_ -notmatch '^\s*;' -and $_ -notmatch '^\s*//' }) -join "`n"
Check ($iss -match 'PrivilegesRequired=lowest') "installer.iss uses PrivilegesRequired=lowest"
Check ($iss -notmatch '\{autopf\}') "installer.iss does not use {autopf}"
Check ($iss -notmatch 'HKLM') "installer.iss has no HKLM writes"
Check ($iss -notmatch 'gen-tap|uninstall-tap') "installer.iss does not run TAP scripts"
Check ($iss -notmatch 'RUNASADMIN') "installer.iss has no RUNASADMIN"

# 8. Current token is NOT elevated (the test itself must be valid).
$identity = [Security.Principal.WindowsIdentity]::GetCurrent()
$principal = New-Object Security.Principal.WindowsPrincipal($identity)
$isAdmin = $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
Check (-not $isAdmin) "test session is non-elevated (no admin token)"

Write-Host ""
Write-Host "Host assertions failures: $script:Failures"
exit $(if ($script:Failures -gt 0) { 1 } else { 0 })
