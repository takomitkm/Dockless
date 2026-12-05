@echo off
setlocal EnableExtensions

REM Push the per-user proxy configuration into the guest's podman-api
REM service. Started in the background by start_vm.bat. It never logs
REM credentials - the config carries only scheme/host/port.
REM
REM Two files must agree, or Podman will silently dial the registry direct:
REM   /etc/conf.d/podman-api        - env inherited by the podman-api daemon
REM   /etc/containers/containers.conf - [engine] env used by `podman pull`

if /I not "%DOCKLESS_PROXY_ENABLED%"=="1" exit /b 0

set "KEY=%DOCKLESS_DATA_DIR%\sshkeys_vm"
if not exist "%KEY%" (
    echo ERROR: SSH key not found: %KEY%
    exit /b 1
)

set "PROXY_SCHEME=%DOCKLESS_PROXY_SCHEME%"
if "%PROXY_SCHEME%"=="" set "PROXY_SCHEME=http"
set "PROXY_PORT=%DOCKLESS_PROXY_PORT%"
if "%PROXY_PORT%"=="" set "PROXY_PORT=7890"

REM QEMU user-mode networking maps its gateway 10.0.2.2 to the host
REM loopback. The guest reaches the host proxy at http://10.0.2.2:<port>.
REM No guestfwd entry is used (one bound at 10.0.2.2 would collide with
REM slirp's own gateway and QEMU exits with WSAEventSelect).
if defined DOCKLESS_GUEST_PROXY_ADDR (set "GUEST_ADDR=%DOCKLESS_GUEST_PROXY_ADDR%") else (set "GUEST_ADDR=10.0.2.2")
set "PROXY_URL=%PROXY_SCHEME%://%GUEST_ADDR%:%PROXY_PORT%"

set "CONF=%TEMP%\dockless-podman-api-%RANDOM%.conf"
set "ENGINE=%TEMP%\dockless-containers-%RANDOM%.conf"
set "LOG=%DOCKLESS_DATA_DIR%\data\logs\proxy-sync.log"
set "SSH_OPTS=-p 2222 -i ""%KEY%"" -o StrictHostKeyChecking=no -o UserKnownHostsFile=NUL -o ConnectTimeout=4 -o BatchMode=yes"

> "%CONF%" (
    echo export HTTP_PROXY=%PROXY_URL%
    echo export HTTPS_PROXY=%PROXY_URL%
    echo export http_proxy=%PROXY_URL%
    echo export https_proxy=%PROXY_URL%
    echo export NO_PROXY=localhost,127.0.0.1,::1
    echo export no_proxy=localhost,127.0.0.1,::1
)
> "%ENGINE%" (
    echo [containers]
    echo http_proxy = false
    echo [engine]
    echo env = ["HTTP_PROXY=%PROXY_URL%", "HTTPS_PROXY=%PROXY_URL%", "NO_PROXY=localhost,127.0.0.1,::1"]
)

for /l %%i in (1,1,90) do (
    ssh %SSH_OPTS% root@127.0.0.1 "echo ready" >nul 2>&1
    if not errorlevel 1 goto :push
    timeout /t 2 /nobreak >nul 2>&1
)
echo proxy sync: SSH did not become ready >> "%LOG%"
exit /b 1

:push
REM Strip CR: batch writes CRLF, but a trailing \r inside HTTP_PROXY makes
REM the URL invalid for Go's proxy parser (silent fallback to a direct dial,
REM which then times out). Keep guest-side configs LF-only.
ssh %SSH_OPTS% root@127.0.0.1 "tr -d '\r' > /etc/conf.d/podman-api && chmod 600 /etc/conf.d/podman-api" < "%CONF%" >nul 2>&1
if errorlevel 1 goto :failed
ssh %SSH_OPTS% root@127.0.0.1 "tr -d '\r' > /etc/containers/containers.conf" < "%ENGINE%" >nul 2>&1
if errorlevel 1 goto :failed
ssh %SSH_OPTS% root@127.0.0.1 "rc-service podman-api restart" >nul 2>&1
if errorlevel 1 goto :failed
echo proxy sync: applied %PROXY_URL% >> "%LOG%"
exit /b 0

:failed
echo proxy sync: guest update failed >> "%LOG%"
exit /b 1
