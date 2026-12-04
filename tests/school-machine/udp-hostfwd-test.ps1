# UDP hostfwd real-traffic test (normal user)
param([string]$RepoRoot='D:\yzd\dockless-test\Dockless',[string]$DataRoot='D:\yzd\dockless-test\dhrun')
$ErrorActionPreference='Continue'
$fail=0
function Check($c,$m){ if($c){Write-Host "[PASS] $m"}else{Write-Host "[FAIL] $m";$script:fail++} }
$key=Join-Path $DataRoot 'sshkeys_vm'
function Ssh($cmd,$timeout=60){
  $bat=Join-Path $env:TEMP ('ut-'+[guid]::NewGuid().ToString('N')+'.bat')
  $out=Join-Path $env:TEMP ('ut-'+[guid]::NewGuid().ToString('N')+'.out')
  Set-Content $bat -Value @('@echo off',('ssh.exe -p 2222 -i "'+$key+'" -o StrictHostKeyChecking=no -o UserKnownHostsFile=NUL -o BatchMode=yes root@127.0.0.1 "'+$cmd+'"')) -Encoding ASCII
  $p=Start-Process cmd.exe -ArgumentList '/c',$bat -WindowStyle Hidden -PassThru -RedirectStandardOutput $out -RedirectStandardError ($out+'.err')
  $p | Wait-Process -Timeout $timeout -ErrorAction SilentlyContinue
  if(-not $p.HasExited){try{$p.Kill()}catch{}}
  $o=Get-Content $out -Raw -ErrorAction SilentlyContinue
  Remove-Item $bat,$out,($out+'.err') -Force -ErrorAction SilentlyContinue
  if(-not $o){$o=''}
  return $o
}

Write-Host "===== UDP hostfwd real traffic ====="
# Guest UDP echo server on 15054 using busybox nc
# BusyBox nc has no UDP -e; use socat from the Alpine repos.
Ssh 'apk add --no-cache socat >/dev/null 2>&1; nohup socat UDP-LISTEN:15054,fork EXEC:cat >/dev/null 2>&1 &' | Out-Null
Start-Sleep -Seconds 2
$qmp=Join-Path $RepoRoot 'tests\school-machine\qmp_hostfwd.py'
$addUdp = & python $qmp -Host 127.0.0.1 -Port 4445 -Add -Proto udp -HostPort 18087 -GuestPort 15054 2>&1
Write-Host $$addUdp
Check ($LASTEXITCODE -eq 0) 'QMP hostfwd_add udp 18087->15054 accepted'

$send=New-Object System.Net.Sockets.UdpClient
$send.Client.ReceiveTimeout=6000
$bytes=[Text.Encoding]::ASCII.GetBytes('DOCKLESS-UDP-PING')
$send.Send($bytes,$bytes.Length,'127.0.0.1',18087) | Out-Null
$ep=New-Object System.Net.IPEndPoint([System.Net.IPAddress]::Any,0)
try {
  $recv=$send.Receive([ref]$ep)
  $text=[Text.Encoding]::ASCII.GetString($recv)
  Write-Host "UDP reply: $text"
  Check ($text -match 'DOCKLESS-UDP-PING') 'UDP echo returned through QEMU hostfwd'
} catch {
  Write-Host "UDP receive failed: $($_.Exception.Message)"
  Check $false 'UDP echo returned through QEMU hostfwd'
}
$send.Close()
& python $qmp -Host 127.0.0.1 -Port 4445 -Remove -Proto udp -HostPort 18087 | Out-Null
Ssh 'pkill -f "socat UDP-LISTEN:15054"' | Out-Null
Write-Host "UDP failures: $fail"
exit $(if($fail -gt 0){1}else{0})
