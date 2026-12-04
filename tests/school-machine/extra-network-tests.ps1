param([string]$RepoRoot = 'D:\yzd\dockless-test\Dockless')
$fail=0
function Check($c,$m){ if($c){Write-Host "[PASS] $m"}else{Write-Host "[FAIL] $m";$script:fail++} }
function Guest($cmd,[int]$t=90){
  $key = Join-Path $RepoRoot 'app\resources\scripts\sshkeys_vm'
  $bat = Join-Path $env:TEMP ("extra-" + [guid]::NewGuid().ToString('N') + '.bat')
  Set-Content $bat -Value @('@echo off', ('ssh.exe -p 2222 -i "' + $key + '" -o StrictHostKeyChecking=no -o UserKnownHostsFile=NUL -o ConnectTimeout=8 -o BatchMode=yes root@127.0.0.1 "' + $cmd + '"')) -Encoding ASCII
  $out = Join-Path $env:TEMP ('extra-' + [guid]::NewGuid().ToString('N') + '.out')
  $err = Join-Path $env:TEMP ('extra-' + [guid]::NewGuid().ToString('N') + '.err')
  $p = Start-Process cmd.exe -ArgumentList '/c', $bat -WindowStyle Hidden -PassThru -RedirectStandardOutput $out -RedirectStandardError $err
  $p | Wait-Process -Timeout $t -ErrorAction SilentlyContinue
  if(-not $p.HasExited){ try{$p.Kill()}catch{}; return $null }
  $o=Get-Content $out -Raw -ErrorAction SilentlyContinue; $e=Get-Content $err -Raw -ErrorAction SilentlyContinue
  Remove-Item $bat,$out,$err -Force -ErrorAction SilentlyContinue
  if(-not $o){$o=''}; if(-not $e){$e=''}
  return @{Exit=$p.ExitCode;Out=$o;Err=$e}
}

Write-Host "===== cgroups ====="
$cg2 = Guest 'mount | grep cgroup; test -f /sys/fs/cgroup/cgroup.controllers && echo CGROUP_V2'
Write-Host $cg2.Out
Check (($cg2.Out + $cg2.Err) -match 'cgroup2' -or ($cg2.Out + $cg2.Err) -match 'CGROUP_V2') "cgroups v2 detected"
Check (($cg2.Out + $cg2.Err) -match 'cgroup') "cgroup filesystem mounted"

Write-Host "===== container DNS ====="
$dns = Guest 'podman run --rm quay.io/libpod/busybox:latest nslookup example.com'
Write-Host $dns.Out; Write-Host $dns.Err
Check ($dns.Exit -eq 0 -and $dns.Out -match 'Address') "container nslookup example.com"

Write-Host "===== container HTTPS ====="
$https = Guest 'podman run --rm quay.io/libpod/busybox:latest wget -qO- https://example.com'
Write-Host $https.Out; Write-Host $https.Err
Check ($https.Exit -eq 0 -and $https.Out -match 'Example Domain') "container wget https://example.com"
if (-not ($https.Exit -eq 0 -and $https.Out -match 'Example Domain')) {
    Write-Host "[INFO] busybox wget lacks TLS; falling back to alpine curl"
    $https2 = Guest 'podman run --rm quay.io/libpod/alpine:latest sh -c "apk add --no-cache curl >/dev/null 2>&1; curl -sS https://example.com"'
    Write-Host $https2.Out
    Check ($https2.Exit -eq 0 -and $https2.Out -match 'Example Domain') "container HTTPS via curl fallback"
}

Write-Host "===== port conflict: Podman ====="
Guest 'podman rm -f pc1 pc2' | Out-Null
$r1 = Guest "podman run -d --name pc1 -p 18084:80 localhost/nginx-local:latest nginx -g 'daemon off;'"
Write-Host $r1.Out; Write-Host $r1.Err
Start-Sleep -Seconds 3
$ps1 = Guest "podman ps --format '{{.Names}} {{.Status}}'"
Write-Host $ps1.Out
Check ($r1.Exit -eq 0 -and $ps1.Out -match 'pc1 +Up') "first container binds 18084 and is Up"
$r2 = Guest "podman run -d --name pc2 -p 18084:80 localhost/nginx-local:latest nginx -g 'daemon off;'"
Write-Host $r2.Out; Write-Host $r2.Err
Check (($r2.Err + $r2.Out) -match 'already in use|address already|bind') "second container on 18084 rejected"
Guest 'podman rm -f pc1 pc2' | Out-Null

Write-Host "===== port conflict: QEMU hostfwd ====="
$l = New-Object System.Net.Sockets.TcpListener([System.Net.IPAddress]::Loopback, 18085)
$l.Start()
$q = & python (Join-Path $RepoRoot 'tests\school-machine\qmp_hostfwd.py') -Host 127.0.0.1 -Port 4445 -Add -Proto tcp -HostPort 18085 -GuestPort 18085 2>&1
Write-Host $q
Check (($q -join ' ') -match 'Could not set up|Error|failed') "QEMU hostfwd add on occupied host port rejected"
$l.Stop()
$q1 = & python (Join-Path $RepoRoot 'tests\school-machine\qmp_hostfwd.py') -Host 127.0.0.1 -Port 4445 -Add -Proto tcp -HostPort 18086 -GuestPort 18086 2>&1
$q2 = & python (Join-Path $RepoRoot 'tests\school-machine\qmp_hostfwd.py') -Host 127.0.0.1 -Port 4445 -Add -Proto tcp -HostPort 18086 -GuestPort 18086 2>&1
Write-Host $q2
Check (($q2 -join ' ') -match 'Could not set up|Error|failed|already') "duplicate hostfwd rule rejected"
& python (Join-Path $RepoRoot 'tests\school-machine\qmp_hostfwd.py') -Host 127.0.0.1 -Port 4445 -Remove -Proto tcp -HostPort 18086 | Out-Null

Write-Host "extra failures: $fail"
exit $(if($fail -gt 0){1}else{0})
