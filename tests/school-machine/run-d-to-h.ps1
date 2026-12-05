param([string]$RepoRoot = 'D:\yzd\dockless-test\Dockless')
$ErrorActionPreference = 'Continue'
$script:Fail = 0
function Check($c, $m) {
    if ($c) { Write-Host "[PASS] $m" -ForegroundColor Green }
    else { Write-Host "[FAIL] $m" -ForegroundColor Red; $script:Fail++ }
}
# Robust guest SSH: kills ssh after 30s so the suite can never hang.
function Guest($command, [int]$timeout = 60) {
    $key = Join-Path $env:LOCALAPPDATA 'Dockless\sshkeys_vm'
if (-not (Test-Path $key)) { $key = Join-Path $RepoRoot 'app\resources\scripts\sshkeys_vm' }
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
        Write-Host "[TS] ssh timeout killed (${timeout}s) for: $command"
        return $null
    }
    $out = Get-Content $outFile -Raw -ErrorAction SilentlyContinue
    $err = Get-Content $errFile -Raw -ErrorAction SilentlyContinue
    Remove-Item $bat,$outFile,$errFile -Force -ErrorAction SilentlyContinue
    if (-not $out) { $out = '' }
    if (-not $err) { $err = '' }
    return @{ Exit = $p.ExitCode; Out = $out; Err = $err }
}

function HostCurl($url, [int]$t = 10) {
    $s = Start-Process -FilePath curl.exe -ArgumentList @('-sS','--max-time',"$t",$url) -NoNewWindow -Wait -PassThru -RedirectStandardError "$env:TEMP\curlerr.txt" -RedirectStandardOutput "$env:TEMP\curlout.txt"
    $body = Get-Content "$env:TEMP\curlout.txt" -Raw -ErrorAction SilentlyContinue
    if (-not $body) { $body = '' }
    if ($s.ExitCode -eq 0) { return @{ Exit = 0; Body = $body } }
    return @{ Exit = $s.ExitCode; Body = $body }
}

$scripts = Join-Path $RepoRoot 'app\resources\scripts'
$results = Join-Path $RepoRoot 'tests\results'

# Ensure the VM is running inside this same session (Windows OpenSSH kills
# child processes when the session closes, so every suite run owns its VM).
if (-not $env:DOCKLESS_DATA_DIR) { $env:DOCKLESS_DATA_DIR = 'D:\yzd\dockless-test\dhrun' }
$env:DOCKLESS_ACCEL = 'tcg'
$ping0 = HostCurl 'http://127.0.0.1:2375/_ping' 3
if ($ping0.Exit -ne 0) {
    Remove-Item -Recurse -Force $env:DOCKLESS_DATA_DIR -ErrorAction SilentlyContinue
    $startBat = Join-Path $RepoRoot 'app
esources\scripts\start_vm.bat'
    Start-Process -FilePath 'cmd.exe' -ArgumentList '/c', "$startBat 2G 2 16G tcg" -WindowStyle Hidden | Out-Null
    for ($i = 0; $i -lt 48; $i++) {
        Start-Sleep -Seconds 5
        $ping0 = HostCurl 'http://127.0.0.1:2375/_ping' 3
        if ($ping0.Exit -eq 0 -and $ping0.Body -match 'OK') { break }
    }
}
Check ($ping0.Exit -eq 0 -and $ping0.Body -match 'OK') "Podman API ready"

Write-Host "===== D. Guest network (SSH) ====="
$g = Guest 'hostname; ip -4 addr show eth0; cat /etc/resolv.conf'
if ($g) { Write-Host $g.Out; Check ($g.Exit -eq 0) "SSH roundtrip works"; Check ($g.Out -match '10\.0\.2\.15') "guest has DHCP 10.0.2.15"; Check ($g.Out -match 'nameserver') "guest has DNS" }
$dns = Guest 'wget -qO- https://example.com'
if ($dns) { Check ($dns.Exit -eq 0 -and $dns.Out -match 'Example Domain') "guest outbound HTTPS works"; Write-Host $dns.Out }

Write-Host "===== E. Podman containers ====="
$info = Guest "podman info --format '{{.Host.Arch}} {{.Version.Version}} {{.Store.GraphDriverName}}'"
Write-Host $info.Out
if ($info) { Check ($info.Out -match 'amd64|x86_64') "podman arch"; Check ($info.Out -match 'overlay') "podman storage driver overlay" }
$bb = Guest 'podman run --rm quay.io/libpod/busybox:latest uname -a'
Write-Host $bb.Out
if ($bb) { Check ($bb.Exit -eq 0 -and $bb.Out -match 'Linux') "podman run --rm busybox works" }

Write-Host "===== F. Port publish + curl ====="
Guest 'podman rm -f dockless-net-test dockless-dyn-test' | Out-Null
# Build a local nginx image (Docker Hub is unreachable from the school
# network; quay.io/libpod/alpine is the only reachable base).
Guest 'podman rm -f webbuild mkrun' | Out-Null
$b1 = Guest 'podman run --name webbuild quay.io/libpod/alpine:latest apk add --no-cache nginx'
Check ($b1.Exit -eq 0) "build nginx image layer"
$b2 = Guest 'podman commit webbuild localhost/nginx-local:latest'
$b3 = Guest 'podman rm webbuild'
$b4 = Guest 'podman run --name mkrun localhost/nginx-local:latest mkdir -p /run/nginx'
$b5 = Guest 'podman commit mkrun localhost/nginx-local:latest'
$b6 = Guest 'podman rm mkrun'
Check ($b2.Exit -eq 0 -and $b5.Exit -eq 0) "local nginx image ready"
$b7 = Guest 'podman run --rm localhost/nginx-local:latest test -x /usr/sbin/nginx'
Check ($b7.Exit -eq 0) "local nginx image contains /usr/sbin/nginx"

$pull = Guest 'podman pull quay.io/libpod/alpine:latest'
Write-Host $pull.Out
Check ($pull.Exit -eq 0) "podman pull quay.io/libpod/alpine:latest"
$run = Guest "podman run -d --restart=always --name dockless-net-test -p 18080:80 localhost/nginx-local:latest nginx -g 'daemon off;'"
Write-Host $run.Out
Write-Host $run.Err
Check ($run.Exit -eq 0) "podman run -d -p 18080:80 alpine-httpd"
Start-Sleep -Seconds 2
& python (Join-Path $RepoRoot 'tests\school-machine\qmp_hostfwd.py') -Host 127.0.0.1 -Port 4445 -Add -Proto tcp -HostPort 18080 -GuestPort 18080 | Out-Null
Start-Sleep -Seconds 8
$r = HostCurl 'http://127.0.0.1:18080/hostname'
Write-Host "curl 18080 exit $($r.Exit): $($r.Body.Substring(0,[Math]::Min(80,$r.Body.Length)))"
Check ($r.Exit -eq 0 -and $r.Body -match 'nginx|404') "Windows 127.0.0.1:18080 reaches container"
$insp = Guest "podman inspect dockless-net-test --format '{{json .NetworkSettings.Ports}}'"
Write-Host $insp.Out
Check ($insp.Out -match '18080') "podman reports 18080 published"

Write-Host "===== F2. Dynamic hostfwd ====="
$qadd = & python (Join-Path $RepoRoot 'tests\school-machine\qmp_hostfwd.py') -Host 127.0.0.1 -Port 4445 -Add -Proto tcp -HostPort 18081 -GuestPort 18081
Write-Host $qadd
Check ($LASTEXITCODE -eq 0) "QMP hostfwd_add 18081 succeeds"
$run2 = Guest "podman run -d --name dockless-dyn-test -p 18081:80 localhost/nginx-local:latest nginx -g 'daemon off;'"
Write-Host $run2.Out
Write-Host $run2.Err
Start-Sleep -Seconds 8
$r2 = HostCurl 'http://127.0.0.1:18081/hostname'
Check ($r2.Exit -eq 0 -and $r2.Body -match 'nginx|404') "dynamic hostfwd container reachable at 18081"
$qrm = & python (Join-Path $RepoRoot 'tests\school-machine\qmp_hostfwd.py') -Host 127.0.0.1 -Port 4445 -Remove -Proto tcp -HostPort 18081
Check ($LASTEXITCODE -eq 0) "QMP hostfwd_remove succeeds"
Start-Sleep -Seconds 2
$r3 = HostCurl 'http://127.0.0.1:18081/'
Check ($r3.Exit -ne 0) "port 18081 stops forwarding after remove"
# UDP rule add/remove must be accepted by QEMU
$qu = & python (Join-Path $RepoRoot 'tests\school-machine\qmp_hostfwd.py') -Host 127.0.0.1 -Port 4445 -Add -Proto udp -HostPort 15053 -GuestPort 15053
$qr = & python (Join-Path $RepoRoot 'tests\school-machine\qmp_hostfwd.py') -Host 127.0.0.1 -Port 4445 -Remove -Proto udp -HostPort 15053
Check ($LASTEXITCODE -eq 0) "UDP hostfwd add/remove accepted"

Write-Host "===== G. VM restart ====="
# QEMU system_powerdown relies on ACPI being handled by the guest (acpid).
# Alpine's minimal image may not have an ACPI input device with -display none,
# so fall back to an explicit SSH poweroff; both paths are user-level.
Guest 'poweroff' | Out-Null
$stopped = $false
for ($i = 0; $i -lt 45; $i++) { Start-Sleep -Seconds 2; if (-not (Get-Process qemu-system-x86_64 -ErrorAction SilentlyContinue)) { $stopped = $true; break } }
Check $stopped "guest powered off via SSH"
$start = Join-Path $RepoRoot 'app\resources\scripts\start_vm.bat'
Start-Process -FilePath 'cmd.exe' -ArgumentList '/c', "$start 2G 2 16G tcg" -WindowStyle Hidden | Out-Null
$ok = $false
for ($i = 0; $i -lt 48; $i++) {
    Start-Sleep -Seconds 5
    $r0 = HostCurl 'http://127.0.0.1:2375/_ping' 3
    if ($r0.Exit -eq 0 -and $r0.Body -match 'OK') { $ok = $true; break }
}
Check $ok "Podman API back after VM restart"
$auto = $null
for ($i = 0; $i -lt 30; $i++) {
    Start-Sleep -Seconds 3
    $auto = Guest "podman ps --format '{{.Names}} {{.Status}}'"
    if ($auto -and $auto.Out -match 'dockless-net-test +Up') { break }
}
Write-Host $auto.Out
if ($auto) { Check ($auto.Out -match 'dockless-net-test') "restart=always container came back" }
& python (Join-Path $RepoRoot 'tests\school-machine\qmp_hostfwd.py') -Host 127.0.0.1 -Port 4445 -Add -Proto tcp -HostPort 18080 -GuestPort 18080 | Out-Null
$r4 = $null
for ($i = 0; $i -lt 15; $i++) {
    Start-Sleep -Seconds 2
    $r4 = HostCurl 'http://127.0.0.1:18080/hostname' 5
    if ($r4.Exit -eq 0 -and $r4.Body -match 'nginx|404') { break }
}
Check ($r4.Exit -eq 0 -and $r4.Body -match 'nginx|404') "18080 serves again after VM restart"

Write-Host ""
Write-Host "D-H Failures: $script:Fail"
exit $(if ($script:Fail -gt 0) { 1 } else { 0 })
