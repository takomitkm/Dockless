param([string]$Zip = 'D:\yzd\dockless-test\Dockless_Portable.zip', [string]$Dest = 'D:\yzd\dockless-test\portable-extract')
$ErrorActionPreference='Continue'; $fail=0
function Check($c,$m){ if($c){Write-Host "[PASS] $m"}else{Write-Host "[FAIL] $m";$script:fail++} }
if (Test-Path $Dest) { Remove-Item -Recurse -Force $Dest }
Expand-Archive -Path $Zip -DestinationPath $Dest -Force
Check (Test-Path (Join-Path $Dest 'portable.mode')) "portable.mode present"
Check (Test-Path (Join-Path $Dest 'Dockless.exe')) "Dockless.exe present"
Check (Test-Path (Join-Path $Dest 'qemu\qemu-system-x86_64.exe')) "QEMU present"
Check (Test-Path (Join-Path $Dest 'guest\alpine.qcow2')) "guest image present"
$env:DOCKLESS_NO_AUTOSTART='1'
$p = Start-Process -FilePath (Join-Path $Dest 'Dockless.exe') -WorkingDirectory $Dest -PassThru
Start-Sleep -Seconds 5
Check (-not $p.HasExited) "portable GUI process starts"
if(-not $p.HasExited){ $p.Refresh(); Check ($p.MainWindowTitle -match 'Dockless') "portable GUI window title"; Stop-Process -Id $p.Id -Force }
Check (Test-Path (Join-Path $Dest 'data\data\logs')) "portable data root created next to exe"
Write-Host "Portable failures: $fail"
exit $(if($fail -gt 0){1}else{0})
