@echo off
setlocal EnableExtensions

REM ============================================================
REM Dockless - graceful guest poweroff over the QEMU forwarded SSH port
REM
REM QEMU user-mode networking forwards:
REM   Windows 127.0.0.1:2222 -> Alpine guest :22
REM The guest address itself (10.0.2.15) is never used from Windows.
REM
REM Usage:
REM   poweroff_vm.bat [host] [port]
REM ============================================================

set "HOST=%~1"
set "PORT=%~2"
if "%HOST%"=="" set "HOST=127.0.0.1"
if "%PORT%"=="" set "PORT=2222"

set "KEY=%LOCALAPPDATA%\Dockless\sshkeys_vm"
if defined DOCKLESS_DATA_DIR set "KEY=%DOCKLESS_DATA_DIR%\sshkeys_vm"
if not exist "%KEY%" set "KEY=%~dp0sshkeys_vm"

if not exist "%KEY%" (
    echo ERROR: SSH key not found: %KEY%
    exit /b 1
)

echo Sending poweroff command to %HOST%:%PORT%...

ssh ^
    -p %PORT% ^
    -i "%KEY%" ^
    -o StrictHostKeyChecking=no ^
    -o UserKnownHostsFile=NUL ^
    -o ConnectTimeout=8 ^
    -o BatchMode=yes ^
    root@%HOST% "poweroff"

if errorlevel 1 (
    echo Failed to power off VM over SSH.
    exit /b 1
)

echo Poweroff command sent successfully.
exit /b 0
