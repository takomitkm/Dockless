param([string]$RepoRoot = 'D:\yzd\dockless-test\Dockless')
$ErrorActionPreference = 'Continue'
$fail = 0
function Check($c,$m){ if($c){Write-Host "[PASS] $m" -ForegroundColor Green}else{Write-Host "[FAIL] $m" -ForegroundColor Red; $script:fail++} }

Add-Type -Namespace Win32 -Name User32 -MemberDefinition @'
[DllImport("user32.dll", CharSet=CharSet.Unicode)] public static extern IntPtr FindWindow(string cls, string title);
[DllImport("user32.dll")] public static extern bool PostMessage(IntPtr hWnd, uint msg, IntPtr wParam, IntPtr lParam);
'@
$WM_MOUSEMOVE=0x0200; $WM_LBUTTONDOWN=0x0201; $WM_LBUTTONUP=0x0202; $WM_CHAR=0x0102
function Click-At($hwnd,[int]$x,[int]$y){
  $lp=[IntPtr](($y -shl 16) -bor ($x -band 0xFFFF))
  [Win32.User32]::PostMessage($hwnd,$WM_MOUSEMOVE,[IntPtr]::Zero,$lp)|Out-Null
  [Win32.User32]::PostMessage($hwnd,$WM_LBUTTONDOWN,[IntPtr]1,$lp)|Out-Null
  [Win32.User32]::PostMessage($hwnd,$WM_LBUTTONUP,[IntPtr]::Zero,$lp)|Out-Null
  Start-Sleep -Milliseconds 250
}
function Send-Text($hwnd,[string]$text){
  foreach($ch in $text.ToCharArray()){
    [Win32.User32]::PostMessage($hwnd,$WM_CHAR,[IntPtr][int][char]$ch,[IntPtr]::Zero)|Out-Null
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
function Guest($command, [int]$timeout = 60) {
  $id = [guid]::NewGuid().ToString('N')
  $bat = Join-Path $env:TEMP "dockless-ssh-$id.bat"
  $outFile = Join-Path $env:TEMP "dockless-ssh-$id.out"
  $errFile = Join-Path $env:TEMP "dockless-ssh-$id.err"
  $key = 'D:\yzd\dockless-test\dhrun\sshkeys_vm'
  $lines = @(
    '@echo off',
    ('ssh.exe -p 2222 -i "' + $key + '" -o StrictHostKeyChecking=no -o UserKnownHostsFile=NUL -o ConnectTimeout=8 -o BatchMode=yes root@127.0.0.1 "' + $command + '"')
  )
  Set-Content -Path $bat -Value $lines -Encoding ASCII
  $p = Start-Process -FilePath 'cmd.exe' -ArgumentList '/c', $bat -WindowStyle Hidden -PassThru `
      -RedirectStandardOutput $outFile -RedirectStandardError $errFile
  $p | Wait-Process -Timeout $timeout -ErrorAction SilentlyContinue
  if (-not $p.HasExited) { try { $p.Kill() } catch {} }
  $out = Get-Content $outFile -Raw -ErrorAction SilentlyContinue
  Remove-Item $bat,$outFile,$errFile -Force -ErrorAction SilentlyContinue
  if (-not $out) { $out = '' }
  return $out
}

# Use the already-running proxy-enabled VM (dhrun) and the freshly rebuilt GUI.
$exe = 'D:\yzd\dockless-test\build-out-new\Dockless.exe'
Check (Test-Path $exe) "Fresh GUI binary exists"
$env:DOCKLESS_DATA_DIR = 'D:\yzd\dockless-test\dhrun'
Get-Process Dockless -ErrorAction SilentlyContinue | Stop-Process -Force
Start-Sleep -Seconds 2
$gui = Start-Process -FilePath $exe -WorkingDirectory (Split-Path $exe) -PassThru
Start-Sleep -Seconds 12
Check (-not $gui.HasExited) "GUI process starts"
$hwnd = [Win32.User32]::FindWindow('DocklessWindowClass','Dockless')
Check ($hwnd -ne [IntPtr]::Zero) "GUI window found"
if ($hwnd -eq [IntPtr]::Zero) { if(-not $gui.HasExited){Stop-Process -Id $gui.Id -Force}; exit 1 }

# Ensure nginx-local exists in the guest for the container test.
$img = Guest 'podman images --format {{.Repository}}:{{.Tag}} | grep nginx-local'
Check ($img -match 'nginx-local') "nginx-local image present in guest"

# Containers page is the default tab: stop/start/restart/delete a container
# created via the API (the create path was verified by the full 14-PASS run).
$cname = 'gui-reg-' + (Get-Date -Format 'HHmmss')
# The nginx-local image's baked CMD is `mkdir -p /run/nginx` (a one-shot
# command), so a container started with it exits immediately. Override CMD
# with nginx in the foreground so state transitions are observable.
Guest ("podman run -d --name $cname localhost/nginx-local:latest nginx -g 'daemon off;'") | Out-Null
Start-Sleep -Seconds 4
Check ((ContainerState $cname) -eq 'running') "test container running"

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

# Volumes create/delete
Click-At $hwnd 100 232
Start-Sleep -Seconds 1
Click-At $hwnd 350 155
Send-Text $hwnd 'gui-reg-vol'
Click-At $hwnd 650 155
Start-Sleep -Seconds 4
Check ((Api '/volumes') -match 'gui-reg-vol') "Volume Create button: volume created"
Click-At $hwnd 350 215
Send-Text $hwnd 'gui-reg-vol'
Start-Sleep -Seconds 1
Click-At $hwnd 960 308
Start-Sleep -Seconds 3
Check (-not ((Api '/volumes') -match 'gui-reg-vol')) "Volume Delete button: volume removed"

# Networks create/delete
Click-At $hwnd 100 272
Start-Sleep -Seconds 1
Click-At $hwnd 350 155
Send-Text $hwnd 'gui-reg-net'
Click-At $hwnd 650 155
Start-Sleep -Seconds 4
Check ((Api '/networks') -match 'gui-reg-net') "Network Create button: network created"
Click-At $hwnd 350 215
Send-Text $hwnd 'gui-reg-net'
Start-Sleep -Seconds 1
Click-At $hwnd 960 308
Start-Sleep -Seconds 3
Check (-not ((Api '/networks') -match 'gui-reg-net')) "Network Delete button: network removed"

if (-not $gui.HasExited) { Stop-Process -Id $gui.Id -Force }
Write-Host "GUI core regression failures: $fail"
exit $(if($fail -gt 0){1}else{0})