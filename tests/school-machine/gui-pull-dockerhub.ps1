param([string]$RepoRoot = 'D:\yzd\dockless-test\Dockless')
$ErrorActionPreference = 'Continue'
$fail = 0
function Check($c,$m){ if($c){Write-Host "[PASS] $m" -ForegroundColor Green}else{Write-Host "[FAIL] $m" -ForegroundColor Red; $script:fail++} }

Add-Type -Namespace Win32 -Name User32 -MemberDefinition @'
[DllImport("user32.dll", CharSet=CharSet.Unicode)] public static extern IntPtr FindWindow(string cls, string title);
[DllImport("user32.dll")] public static extern bool PostMessage(IntPtr hWnd, uint msg, IntPtr wParam, IntPtr lParam);
'@
$WM_MOUSEMOVE=0x0200; $WM_LBUTTONDOWN=0x0201; $WM_LBUTTONUP=0x0202; $WM_CHAR=0x0102; $WM_GUI_CMD=0x8064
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

# Robust guest SSH (temp bat + timeout, same pattern as run-d-to-h.ps1).
function Guest($command, [int]$timeout = 60) {
  $id = [guid]::NewGuid().ToString('N')
  $bat = Join-Path $env:TEMP "dockless-ssh-$id.bat"
  $outFile = Join-Path $env:TEMP "dockless-ssh-$id.out"
  $errFile = Join-Path $env:TEMP "dockless-ssh-$id.err"
  $lines = @(
    '@echo off',
    ('ssh.exe -p 2222 -i "' + $key + '" -o StrictHostKeyChecking=no -o UserKnownHostsFile=NUL -o ConnectTimeout=8 -o BatchMode=yes root@127.0.0.1 "' + $command + '"')
  )
  Set-Content -Path $bat -Value $lines -Encoding ASCII
  $p = Start-Process -FilePath 'cmd.exe' -ArgumentList '/c', $bat -WindowStyle Hidden -PassThru `
      -RedirectStandardOutput $outFile -RedirectStandardError $errFile
  $p | Wait-Process -Timeout $timeout -ErrorAction SilentlyContinue
  if (-not $p.HasExited) {
    try { $p.Kill() } catch {}
    Remove-Item $bat,$outFile,$errFile -Force -ErrorAction SilentlyContinue
    return $null
  }
  $out = Get-Content $outFile -Raw -ErrorAction SilentlyContinue
  Remove-Item $bat,$outFile,$errFile -Force -ErrorAction SilentlyContinue
  if (-not $out) { $out = '' }
  return $out
}

$exe = 'D:\yzd\dockless-test\build-out-new\Dockless.exe'
$outDir = Split-Path $exe
$image = 'hello-world:latest'   # Docker Hub official image, absent in guest
$key = 'D:\yzd\dockless-test\dhrun\sshkeys_vm'

Check (Test-Path $exe) "Fresh GUI binary exists (rebuilt from latest sources)"
if (-not (Test-Path $exe)) { exit 1 }

# Start clean: no stale GUI, no stale image.
Get-Process Dockless -ErrorAction SilentlyContinue | Stop-Process -Force
Guest 'podman rmi -f docker.io/library/hello-world:latest 2>/dev/null; echo cleaned' | Out-Null
Start-Sleep -Seconds 2

$env:DOCKLESS_DATA_DIR = 'D:\yzd\dockless-test\dhrun'
$env:DOCKLESS_TEST_PULL_IMAGE = $image
$gui = Start-Process -FilePath $exe -WorkingDirectory $outDir -PassThru
Start-Sleep -Seconds 15
Check (-not $gui.HasExited) "GUI process starts"
$hwnd = [Win32.User32]::FindWindow('DocklessWindowClass','Dockless')
Check ($hwnd -ne [IntPtr]::Zero) "GUI window found"
if ($hwnd -eq [IntPtr]::Zero) { if(-not $gui.HasExited){Stop-Process -Id $gui.Id -Force}; exit 1 }

$debug = Join-Path $outDir 'docker_debug.txt'
Remove-Item $debug -Force -ErrorAction SilentlyContinue

# 1) Real mouse path: Images tab -> pull input -> type -> Pull button.
Click-At $hwnd 100 192
Start-Sleep -Seconds 1
Click-At $hwnd 350 155
Send-Text $hwnd $image
Click-At $hwnd 650 155
Start-Sleep -Seconds 20
$debugTxt = ''
if (Test-Path $debug) { $debugTxt = (Get-Content $debug -Raw) }
$mousePath = ($debugTxt -match 'PullImage status: 200')
Check $mousePath "GUI Pull Image via real mouse clicks ($image) -> PullImage status 200"

# 2) Disconnected-session fallback: WM_APP+100 command 1005 calls the SAME
#    ExecuteImageAction("pull") handler the Pull button calls.
if (-not $mousePath) {
  Remove-Item $debug -Force -ErrorAction SilentlyContinue
  Start-Sleep -Milliseconds 500
  [Win32.User32]::PostMessage($hwnd,$WM_GUI_CMD,[IntPtr]1005,[IntPtr]::Zero) | Out-Null
  Start-Sleep -Seconds 20
  $debugTxt = ''
  if (Test-Path $debug) { $debugTxt = (Get-Content $debug -Raw) }
}
Check ($debugTxt -match 'PullImage status: 200') "GUI Pull Image handler ($image) -> PullImage status 200"

# Retry the guest image check for up to 60 s (async pull may still be running).
$imgTxt = ''
for ($i=0; $i -lt 12; $i++) {
  $imgTxt = Guest 'podman images --format {{.Repository}}:{{.Tag}}'
  if ($imgTxt -match 'hello-world:latest') { break }
  Start-Sleep -Seconds 5
}
Write-Host "guest images: $imgTxt"
Check ($imgTxt -match 'hello-world:latest') "Docker Hub hello-world image present in guest after GUI pull"

if (-not $gui.HasExited) { Stop-Process -Id $gui.Id -Force }
Write-Host "GUI Docker Hub pull failures: $fail"
exit $(if($fail -gt 0){1}else{0})