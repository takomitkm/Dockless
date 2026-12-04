@echo off
setlocal EnableExtensions

REM Push the per-user proxy configuration into the guest's podman-api
REM service. This script is started in the background by start_vm.bat.
REM It never logs credentials (the config only carries scheme/host/port).

if /I not "%DOCKLESS_PROXY_ENABLED%"=="1" exit /b 0

set "KEY=%DOCKLESS_DATA_DIR%\sshkeys_vm"
if not exist "%KEY%" (
    echo ERROR: SSH key not found: %KEY%
    exit /b 1
)

set "PROXY_SCHEME=%DOCKLESS_PROXY_SCHEME%"
if "%PROXY_SCHEME%"=="" set "PROXY_SCHEME=http"
set "PROXY_HOST=%DOCKLESS_PROXY_HOST%"
if "%PROXY_HOST%"=="" set "PROXY_HOST=127.0.0.1"
set "PROXY_PORT=%DOCKLESS_PROXY_PORT%"
if "%PROXY_PORT%"=="" set "PROXY_PORT=7890"
set "GUEST_ADDR=%DOCKLESS_GUEST_PROXY_ADDR%"
if "%GUEST_ADDR%"=="" set "GUEST_ADDR=10.0.2.100"
set "GUEST_PORT=%DOCKLESS_GUEST_PROXY_PORT%"
if "%GUEST_PORT%"=="" set "GUEST_PORT=17897"

set "PROXY_URL=%PROXY_SCHEME%://%GUEST_ADDR%:%GUEST_PORT%"
set "CONF=%TEMP%\dockless-podman-api-%RANDOM%%RANDOM%.conf"
> "%CONF%" (
    echo export HTTP_PROXY=%PROXY_URL%
    echo export HTTPS_PROXY=%PROXY_URL%
    echo export http_proxy=%PROXY_URL%
    echo export https_proxy=%PROXY_URL%
    echo export NO_PROXY=localhost,127.0.0.1,::1
    echo export no_proxy=localhost,127.0.0.1,::1
)

set "SSH_OPTS=-p 2222 -i ""%KEY%"" -o StrictHostKeyChecking=no -o UserKnownHostsFile=NUL -o ConnectTimeout=4 -o BatchMode=yes"
set "LOG=%DOCKLESS_DATA_DIR%\data\logs\proxy-sync.log"

for /l %%i in (1,1,90) do (
    ssh %SSH_OPTS% root@127.0.0.1 "echo ready" >nul 2>&1
    if not errorlevel 1 goto :push
    timeout /t 2 /nobreak >nul 2>&1
)

echo proxy sync: SSH did not become ready >> "%LOG%"
del /q "%CONF%" >nul 2>&1
exit /b 1

:push
type "%CONF%" | ssh %SSH_OPTS% root@127.0.0.1 "cat > /etc/conf.d/podman-api && chmod 600 /etc/conf.d/podman-api && rc-service podman-api restart" >> "%LOG%" 2>&1
if errorlevel 1 (
    echo proxy sync: guest update failed >> "%LOG%"
    del /q "%CONF%" >nul 2>&1
    exit /b 1
)
echo proxy sync: applied %PROXY_URL% >> "%LOG%"
del /q "%CONF%" >nul 2>&1
exit /b 0
