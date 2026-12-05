param([string]$RepoRoot = 'D:\yzd\dockless-test\Dockless')
$ErrorActionPreference = 'Continue'
$fail = 0
function Check($c,$m){ if($c){Write-Host "[PASS] $m" -ForegroundColor Green}else{Write-Host "[FAIL] $m" -ForegroundColor Red; $script:fail++} }

Add-Type -Namespace Win32 -Name User32 -MemberDefinition @'
[DllImport("user32.dll", CharSet=CharSet.Unicode)] public static extern IntPtr FindWindow(string cls, string title);
[DllImport("user32.dll")] public static extern bool PostMessage(IntPtr hWnd, uint msg, IntPtr wParam, IntPtr lParam);
[DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr hWnd);
public struct RECT { public int Left, Top, Right, Bottom; }
'@

$WM_MOUSEMOVE = 0x0200
$WM_LBUTTONDOWN = 0x0201
$WM_LBUTTONUP = 0x0202
$WM_CHAR = 0x0102
$WM_GUI_CMD = 0x8064

function Click-At($hwnd, [int]$x, [int]$y) {
    $lp = [IntPtr](($y -shl 16) -bor ($x -band 0xFFFF))
    [Win32.User32]::PostMessage($hwnd, $WM_MOUSEMOVE, [IntPtr]::Zero, $lp) | Out-Null
    [Win32.User32]::PostMessage($hwnd, $WM_LBUTTONDOWN, [IntPtr]1, $lp) | Out-Null
    [Win32.User32]::PostMessage($hwnd, $WM_LBUTTONUP, [IntPtr]::Zero, $lp) | Out-Null
    Start-Sleep -Milliseconds 250
}
function Send-Text($hwnd, [string]$text) {
    foreach ($ch in $text.ToCharArray()) {
        [Win32.User32]::PostMessage($hwnd, $WM_CHAR, [IntPtr][int][char]$ch, [IntPtr]::Zero) | Out-Null
        Start-Sleep -Milliseconds 12
    }
    Start-Sleep -Milliseconds 300
}
function Api($path) { ((& curl.exe -sS --max-time 10 "http://127.0.0.1:2375/v1.40$path" 2>&1) -join "`n") }
function ContainerState($name) {
    $j = (Api '/containers/json?all=true') | ConvertFrom-Json
    $c = $j | Where-Object { $_.Names -contains "/$name" }
    if ($null -eq $c) { return 'absent' }
    return $c.State
}
function Guest($cmd) {
    $key = Join-Path $env:LOCALAPPDATA 'Dockless\sshkeys_vm'
if (-not (Test-Path $key)) { $key = Join-Path $RepoRoot 'app\resources\scripts\sshkeys_vm' }
    $bat = Join-Path $env:TEMP ('gm-' + [guid]::NewGuid().ToString('N') + '.bat')
    $out = Join-Path $env:TEMP ('gm-' + [guid]::NewGuid().ToString('N') + '.out')
    $err = Join-Path $env:TEMP ('gm-' + [guid]::NewGuid().ToString('N') + '.err')
    Set-Content $bat -Value @('@echo off', ('ssh.exe -p 2222 -i "' + $key + '" -o StrictHostKeyChecking=no -o UserKnownHostsFile=NUL -o ConnectTimeout=8 -o BatchMode=yes root@127.0.0.1 "' + $cmd + '"')) -Encoding ASCII
    $p = Start-Process cmd.exe -ArgumentList '/c', $bat -WindowStyle Hidden -PassThru -RedirectStandardOutput $out -RedirectStandardError $err
    $p | Wait-Process -Timeout 30 -ErrorAction SilentlyContinue
    if (-not $p.HasExited) { try { $p.Kill() } catch {} }
    Remove-Item $bat,$out,$err -Force -ErrorAction SilentlyContinue
}

# This GUI test owns a clean VM so container/image state is deterministic
# and its Stop/Start cycles never reuse a stale runtime disk.
$dataRoot = 'D:\yzd\dockless-test\runtime-gui'
Get-Process qemu-system-x86_64 -ErrorAction SilentlyContinue | Stop-Process -Force
Remove-Item -Recurse -Force $dataRoot -ErrorAction SilentlyContinue
$env:DOCKLESS_DATA_DIR = $dataRoot
$env:DOCKLESS_ACCEL = 'tcg'
$startBat = Join-Path $RepoRoot 'app\resources\scripts\start_vm.bat'
Start-Process -FilePath 'cmd.exe' -ArgumentList '/c', "$startBat 2G 2 16G tcg" -WindowStyle Hidden | Out-Null
$apiReady = $false
for ($i = 0; $i -lt 60; $i++) {
    Start-Sleep -Seconds 5
    $p = & curl.exe -sS --max-time 2 http://127.0.0.1:2375/_ping 2>$null
    if ($LASTEXITCODE -eq 0 -and ($p -join '') -match 'OK') { $apiReady = $true; break }
}
Check $apiReady "Dedicated VM for GUI test: Podman API ready"
if (-not $apiReady) { Write-Host "GUI menu aborted: VM not ready"; exit 1 }

# Seed the web image into the fresh VM (Docker Hub is blocked on this
# network; build from the reachable quay.io base like the other suites).
$key0 = Join-Path $env:LOCALAPPDATA 'Dockless\sshkeys_vm'
if (-not (Test-Path $key0)) { $key0 = Join-Path $RepoRoot 'app\resources\scripts\sshkeys_vm' }
$seed = Join-Path $env:TEMP 'gui-seed.bat'
Set-Content $seed -Value @('@echo off', ('ssh.exe -p 2222 -i "' + $key0 + '" -o StrictHostKeyChecking=no -o UserKnownHostsFile=NUL -o ConnectTimeout=8 -o BatchMode=yes root@127.0.0.1 "podman pull quay.io/libpod/alpine:latest"'), ('ssh.exe -p 2222 -i "' + $key0 + '" -o StrictHostKeyChecking=no -o UserKnownHostsFile=NUL -o ConnectTimeout=8 -o BatchMode=yes root@127.0.0.1 "podman run --name webbuild quay.io/libpod/alpine:latest apk add --no-cache nginx"'), ('ssh.exe -p 2222 -i "' + $key0 + '" -o StrictHostKeyChecking=no -o UserKnownHostsFile=NUL -o ConnectTimeout=8 -o BatchMode=yes root@127.0.0.1 "podman commit --change ''CMD [\"nginx\",\"-g\",\"daemon off;\"]'' webbuild localhost/nginx-local:latest"'), ('ssh.exe -p 2222 -i "' + $key0 + '" -o StrictHostKeyChecking=no -o UserKnownHostsFile=NUL -o ConnectTimeout=8 -o BatchMode=yes root@127.0.0.1 "podman rm webbuild"')) -Encoding ASCII
& cmd.exe /c $seed | Out-Null
Remove-Item $seed -Force -ErrorAction SilentlyContinue

$cname = 'gui-menu-' + (Get-Date -Format 'HHmmss')
$debug = Join-Path $RepoRoot 'build-out\docker_debug.txt'
Remove-Item $debug -Force -ErrorAction SilentlyContinue

$exe = Join-Path $RepoRoot 'build-out\Dockless.exe'
$gui = Start-Process -FilePath $exe -WorkingDirectory (Split-Path $exe) -PassThru
Start-Sleep -Seconds 10
Check (-not $gui.HasExited) "GUI process starts"
$hwnd = [Win32.User32]::FindWindow('DocklessWindowClass', 'Dockless')
Check ($hwnd -ne [IntPtr]::Zero) "GUI window found"

# Images: pull
Click-At $hwnd 100 192
Start-Sleep -Seconds 1
Click-At $hwnd 350 155
Send-Text $hwnd 'quay.io/libpod/alpine:latest'
Click-At $hwnd 650 155
Start-Sleep -Seconds 8
$debug = Join-Path (Split-Path $exe) 'docker_debug.txt'
$debugOk = $false
if (Test-Path $debug) { $debugOk = (Select-String -Path $debug -Pattern 'PullImage status: 200' -Quiet) }
Check $debugOk "Pull Image button triggers DockerClient.PullImage (HTTP 200)"
# leave only nginx-local in the list so the first row is deterministic
Guest 'podman rmi -f quay.io/libpod/alpine:latest'
Start-Sleep -Seconds 1
# Images: filter to nginx-local so the first row is deterministic
Click-At $hwnd 400 220
Send-Text $hwnd 'nginx-local'
Start-Sleep -Seconds 2
Click-At $hwnd 960 362
Start-Sleep -Seconds 1
Click-At $hwnd 650 340
Send-Text $hwnd $cname
Click-At $hwnd 650 325
Send-Text $hwnd '18086:80'
Click-At $hwnd 658 557
Start-Sleep -Seconds 10
Check ((ContainerState $cname) -eq 'running') "Create Container dialog: container running"
$r = & curl.exe -sS --max-time 6 http://127.0.0.1:18086/ 2>&1
Check ($LASTEXITCODE -eq 0 -and (($r -join '') -match 'nginx|404')) "GUI-created container port 18086 reachable"

# Containers: stop/start/restart/delete
Click-At $hwnd 100 152
Start-Sleep -Seconds 2
Click-At $hwnd 400 280
Send-Text $hwnd $cname
Start-Sleep -Seconds 1
Click-At $hwnd 960 363
Start-Sleep -Seconds 3
Check ((ContainerState $cname) -eq 'exited') "Stop button: container exited"
Click-At $hwnd 960 363
Start-Sleep -Seconds 4
Check ((ContainerState $cname) -eq 'running') "Start button: container running"
Click-At $hwnd 1000 363
Start-Sleep -Seconds 4
Check ((ContainerState $cname) -eq 'running') "Restart button: container running"
Click-At $hwnd 1040 363
Start-Sleep -Seconds 4
Check ((ContainerState $cname) -eq 'absent') "Delete button: container removed"

# Volumes: create/delete
Click-At $hwnd 100 232
Start-Sleep -Seconds 1
Click-At $hwnd 350 155
Send-Text $hwnd 'gui-vol'
Click-At $hwnd 650 155
Start-Sleep -Seconds 4
Check ((Api '/volumes') -match 'gui-vol') "Volume Create button: volume created"
Click-At $hwnd 350 215
Send-Text $hwnd 'gui-vol'
Start-Sleep -Seconds 1
Click-At $hwnd 960 308
Start-Sleep -Seconds 3
Check (-not ((Api '/volumes') -match 'gui-vol')) "Volume Delete button: volume removed"

# Networks: create/delete
Click-At $hwnd 100 272
Start-Sleep -Seconds 1
Click-At $hwnd 350 155
Send-Text $hwnd 'gui-net'
Click-At $hwnd 650 155
Start-Sleep -Seconds 4
Check ((Api '/networks') -match 'gui-net') "Network Create button: network created"
Click-At $hwnd 350 215
Send-Text $hwnd 'gui-net'
Start-Sleep -Seconds 1
Click-At $hwnd 960 308
Start-Sleep -Seconds 3
Check (-not ((Api '/networks') -match 'gui-net')) "Network Delete button: network removed"

# VM Logs button
$cmdsBefore = @(Get-Process cmd -ErrorAction SilentlyContinue).Count
Click-At $hwnd 1160 755
Start-Sleep -Seconds 3
$cmdsAfter = @(Get-Process cmd -ErrorAction SilentlyContinue).Count
Check ($cmdsAfter -gt $cmdsBefore) "VM Logs button spawned a log window"
Get-Process cmd -ErrorAction SilentlyContinue | Where-Object { $_.MainWindowTitle -like 'VM Log*' } | Stop-Process -Force -ErrorAction SilentlyContinue

# GUI command hook = same handlers as tray menu items
function GuiCmd([int]$cmd) { [Win32.User32]::PostMessage($hwnd, $WM_GUI_CMD, [IntPtr]$cmd, [IntPtr]::Zero) | Out-Null }

# Stop VM via GUI handler (same as tray Stop VM; SSH shutdown fallback)
GuiCmd 1003
$stopped = $false
for ($i = 0; $i -lt 40; $i++) { Start-Sleep -Seconds 2; if (-not (Get-Process qemu-system-x86_64 -ErrorAction SilentlyContinue)) { $stopped = $true; break } }
Check $stopped "SSH shutdown (GUI Stop VM handler): qemu process exits"

# Start VM again from the status bar (VM: Stopped [Start]) = GUI VM restart
Start-Sleep -Seconds 2
Click-At $hwnd 70 755
$sawStart = $false
for ($i = 0; $i -lt 120; $i++) { Start-Sleep -Seconds 2; if (Get-Process qemu-system-x86_64 -ErrorAction SilentlyContinue) { $sawStart = $true; break } }
Check $sawStart "VM Restart (GUI status bar Start): qemu process starts again"
# GUI exit via tray command 1004
GuiCmd 1004
Start-Sleep -Seconds 3
Check ($gui.HasExited) "GUI Exit (tray command handler): process exits"
if (-not $gui.HasExited) { Stop-Process -Id $gui.Id -Force }

Write-Host "GUI menu failures: $fail"
exit $(if($fail -gt 0){1}else{0})
