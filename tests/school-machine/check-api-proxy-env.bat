@echo off
REM Report proxy env of the running podman-api service process.
REM Kept as a .bat because $(...) in an ssh argument is mangled by both
REM PowerShell and cmd.exe; running ssh from a batch file is reliable.
set "KEY=%DOCKLESS_TEST_SSH_KEY%"
if "%KEY%"=="" set "KEY=%LOCALAPPDATA%\Dockless\sshkeys_vm"
if not exist "%KEY%" set "KEY=%~dp0..\..\app\resources\scripts\sshkeys_vm"
ssh.exe -p 2222 -i "%KEY%" -o StrictHostKeyChecking=no -o UserKnownHostsFile=NUL -o ConnectTimeout=8 -o BatchMode=yes root@127.0.0.1 "for p in $(pgrep -f 'podman system service'); do echo PID=$p; tr '\0' '\n' < /proc/$p/environ | grep -iE '^(HTTP|HTTPS)_PROXY='; done"
