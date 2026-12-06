@echo off
setlocal EnableExtensions

REM ============================================================
REM Dockless - Alpine/Podman VM launcher (no admin, no TAP, TCG)
REM
REM Usage:
REM   start_vm.bat <RAM> <CPU> <DISK_SIZE> [ACCEL]
REM
REM Example:
REM   start_vm.bat 2G 2 16G tcg
REM
REM ACCEL is one of:
REM   tcg   pure software emulation (default; no hardware virtualization)
REM   whpx  Windows Hypervisor Platform (needs Hyper-V + nested virtualization)
REM   auto  prefer whpx, fall back to tcg (QEMU's accel=whpx:tcg chain)
REM
REM Layout assumed (install dir and portable ZIP are identical):
REM   <app>\Dockless.exe
REM   <app>\scripts\start_vm.bat   <- this file
REM   <app>\qemu\qemu-system-x86_64.exe
REM   <app>\kernel\vmlinuz-virt
REM   <app>\kernel\initramfs-virt
REM   <app>\guest\alpine.qcow2      read-only base image
REM Runtime data (writable):
REM   %LOCALAPPDATA%\Dockless\data\disks\alpine.qcow2   qcow2 overlay
REM   %LOCALAPPDATA%\Dockless\data\logs\vm_log.txt
REM   %LOCALAPPDATA%\Dockless\data\state\qemu.cmdline
REM Portable mode: put a file named "portable.mode" next to Dockless.exe,
REM then runtime data lives in <app>\data instead.
REM ============================================================

set "APP=%~dp0.."
pushd "%APP%" >nul 2>&1
if errorlevel 1 (
    echo ERROR: cannot enter app directory: %APP%
    exit /b 1
)
set "APP=%CD%"
popd >nul

REM Locate qemu/kernel/guest in both layouts:
REM   install/portable: <app>\{qemu,kernel,guest}
REM   source tree:      <repo>\app\resources\scripts -> <repo>\{bin\qemu,kernel,guest}
set "QEMU_ROOT="
for %%D in ("%APP%\qemu" "%APP%\bin\qemu" "%APP%\..\bin\qemu" "%APP%\..\..\bin\qemu") do (
    if not defined QEMU_ROOT if exist "%%~fD\qemu-system-x86_64.exe" set "QEMU_ROOT=%%~fD"
)
if not defined QEMU_ROOT set "QEMU_ROOT=%APP%\qemu"

set "KERNEL_DIR="
for %%D in ("%APP%\kernel" "%APP%\..\kernel" "%APP%\..\..\kernel") do (
    if not defined KERNEL_DIR if exist "%%~fD\vmlinuz-virt" set "KERNEL_DIR=%%~fD"
)
if not defined KERNEL_DIR set "KERNEL_DIR=%APP%\kernel"

set "GUEST_DIR="
for %%D in ("%APP%\guest" "%APP%\..\guest" "%APP%\..\..\guest" "%APP%\vm" "%APP%\..\vm") do (
    if not defined GUEST_DIR if exist "%%~fD\alpine.qcow2" set "GUEST_DIR=%%~fD"
)
if not defined GUEST_DIR set "GUEST_DIR=%APP%\guest"

set "SCRIPTS_DIR=%~dp0"
set "QEMU=%QEMU_ROOT%\qemu-system-x86_64.exe"
set "QEMU_IMG=%QEMU_ROOT%\qemu-img.exe"

REM ============================================================
REM Arguments and defaults
REM ============================================================

set "RAM=%~1"
set "CPU=%~2"
set "VMDK_SIZE=%~3"
set "ACCEL=%~4"

if "%RAM%"=="" set "RAM=2G"
if "%CPU%"=="" set "CPU=2"
if "%VMDK_SIZE%"=="" set "VMDK_SIZE=16G"
REM Accelerator: tcg (default, no hardware virtualization needed),
REM whpx (Hyper-V) or auto (prefer whpx, fall back to tcg).
if "%ACCEL%"=="" set "ACCEL=tcg"
if defined DOCKLESS_ACCEL set "ACCEL=%DOCKLESS_ACCEL%"
if defined DOCKLESS_QMP_PORT (set "QMP_PORT=%DOCKLESS_QMP_PORT%") else (set "QMP_PORT=4445")

REM Optional host HTTP/SOCKS proxy exposed to the guest. QEMU user-mode
REM networking already maps the guest gateway 10.0.2.2 to the host loopback,
REM so the guest reaches the host proxy directly at http://10.0.2.2:<PROXY_PORT>.
REM No guestfwd entry is used (guestfwd on 10.0.2.2 would collide with
REM slirp's own gateway).
if defined DOCKLESS_PROXY_ENABLED (set "PROXY_ENABLED=%DOCKLESS_PROXY_ENABLED%") else (set "PROXY_ENABLED=0")
if defined DOCKLESS_PROXY_SCHEME (set "PROXY_SCHEME=%DOCKLESS_PROXY_SCHEME%") else (set "PROXY_SCHEME=http")
if defined DOCKLESS_PROXY_HOST (set "PROXY_HOST=%DOCKLESS_PROXY_HOST%") else (set "PROXY_HOST=127.0.0.1")
if defined DOCKLESS_PROXY_PORT (set "PROXY_PORT=%DOCKLESS_PROXY_PORT%") else (set "PROXY_PORT=7890")
REM 10.0.2.2 is fixed by QEMU user networking (gateway -> host loopback).
if defined DOCKLESS_GUEST_PROXY_ADDR (set "GUEST_PROXY_ADDR=%DOCKLESS_GUEST_PROXY_ADDR%") else (set "GUEST_PROXY_ADDR=10.0.2.2")

if /I "%CPU%"=="max" set "CPU=%NUMBER_OF_PROCESSORS%"

REM ============================================================
REM Writable data root (never inside the install directory)
REM ============================================================

if defined DOCKLESS_DATA_DIR (
    set "DATA_ROOT=%DOCKLESS_DATA_DIR%"
) else if exist "%APP%\portable.mode" (
    set "DATA_ROOT=%APP%\data"
) else (
    set "DATA_ROOT=%LOCALAPPDATA%\Dockless"
)

set "DISK_DIR=%DATA_ROOT%\data\disks"
set "VM_DIR=%DATA_ROOT%\data\vm"
set "LOG_DIR=%DATA_ROOT%\data\logs"
set "STATE_DIR=%DATA_ROOT%\data\state"
set "CONFIG_DIR=%DATA_ROOT%\config"

if not exist "%DISK_DIR%" mkdir "%DISK_DIR%"
if not exist "%VM_DIR%" mkdir "%VM_DIR%"
if not exist "%LOG_DIR%" mkdir "%LOG_DIR%"
if not exist "%STATE_DIR%" mkdir "%STATE_DIR%"
if not exist "%CONFIG_DIR%" mkdir "%CONFIG_DIR%"

set "VM_LOG=%LOG_DIR%\vm_log.txt"
set "PREV_LOG=%LOG_DIR%\vm_prev.log"

REM ============================================================
REM Validate QEMU / kernel / guest image
REM ============================================================

if not exist "%QEMU%" (
    echo ERROR: QEMU not found: %QEMU%
    exit /b 1
)
if not exist "%QEMU_IMG%" (
    echo ERROR: qemu-img not found: %QEMU_IMG%
    exit /b 1
)
if not exist "%KERNEL_DIR%\vmlinuz-virt" (
    echo ERROR: kernel not found: %KERNEL_DIR%\vmlinuz-virt
    exit /b 1
)
if not exist "%KERNEL_DIR%\initramfs-virt" (
    echo ERROR: initramfs not found: %KERNEL_DIR%\initramfs-virt
    exit /b 1
)
if not exist "%GUEST_DIR%\alpine.qcow2" (
    echo ERROR: Alpine guest image not found: %GUEST_DIR%\alpine.qcow2
    exit /b 1
)

REM ============================================================
REM Writable qcow2 overlay backed by the read-only base image.
REM The base image stays pristine, so re-installing the app or
REM deleting the overlay resets the guest without touching {app}.
REM ============================================================

set "BASE_DISK=%GUEST_DIR%\alpine.qcow2"
set "DISK=%DISK_DIR%\alpine.qcow2"

if not exist "%DISK%" (
    echo Creating writable qcow2 overlay...
    "%QEMU_IMG%" create -f qcow2 -F qcow2 -b "%BASE_DISK%" "%DISK%"
    if errorlevel 1 (
        echo ERROR: failed to create qcow2 overlay.
        exit /b 1
    )
)

REM ============================================================
REM Per-install SSH key (never shipped in the repository/installer).
REM The public key is injected into the guest through QEMU fw_cfg; the
REM private key stays in the current user's data directory.
REM ============================================================

if not exist "%DATA_ROOT%\sshkeys_vm" (
    if exist "%APP%\scripts\sshkeys_vm" (
        REM migration from the old shared-key layout
        copy /y "%APP%\scripts\sshkeys_vm" "%DATA_ROOT%\sshkeys_vm" >nul
    )
)
if not exist "%DATA_ROOT%\sshkeys_vm" (
    where ssh-keygen >nul 2>&1
    if not errorlevel 1 call :make_key
)
if not exist "%DATA_ROOT%\sshkeys_vm" (
    echo ERROR: SSH key generation failed.
    exit /b 1
)
REM Windows OpenSSH refuses private keys readable by others. Tighten the
REM ACL to the current user only; this is a per-user file, no admin needed.
icacls "%DATA_ROOT%\sshkeys_vm" /inheritance:r /grant:r "%USERNAME%:F" >nul 2>&1
if not exist "%DATA_ROOT%\sshkeys_vm.pub" (
if exist "%DATA_ROOT%\sshkeys_vm.pub" icacls "%DATA_ROOT%\sshkeys_vm.pub" /inheritance:r /grant:r "%USERNAME%:F" >nul 2>&1
    where ssh-keygen >nul 2>&1
    if not errorlevel 1 call :make_pub
)
set "DOCKLESS_DATA_DIR=%DATA_ROOT%"
set "DOCKLESS_PROXY_ENABLED=%PROXY_ENABLED%"
set "DOCKLESS_PROXY_SCHEME=%PROXY_SCHEME%"
set "DOCKLESS_PROXY_HOST=%PROXY_HOST%"
set "DOCKLESS_PROXY_PORT=%PROXY_PORT%"
set "DOCKLESS_GUEST_PROXY_ADDR=%GUEST_PROXY_ADDR%"

REM ============================================================
REM Log rotation
REM ============================================================

if exist "%VM_LOG%" move /y "%VM_LOG%" "%PREV_LOG%" >nul 2>&1

REM ============================================================
REM CPU model and accelerator selection
REM
REM   tcg  : pure software emulation. Works on every machine, no
REM          hardware virtualization and no Hyper-V required.
REM   whpx : Windows Hypervisor Platform. Needs Hyper-V + nested
REM          virtualization; fails on hosts without them.
REM   auto : prefer whpx, fall back to tcg (QEMU's accel=whpx:tcg
REM          chain does this itself and prints "falling back to tcg").
REM          Same install works on hosts with and without it.
REM ============================================================

if /I "%ACCEL%"=="auto" (
    REM accel= chain lives on -machine, so -accel must not be passed.
    set "MACHINE_OPT=q35,accel=whpx:tcg"
    set "ACCEL_OPT="
    REM "max" is not available under whpx - no host CPU model - and
    REM qemu64 also runs fine under tcg.
    set "CPU_MODEL=qemu64,+cx16,+popcnt,+ssse3,+sse4.1,+sse4.2"
) else (
    set "MACHINE_OPT=q35"
    set "ACCEL_OPT=-accel %ACCEL%"
    if /I "%ACCEL%"=="tcg" (
        set "CPU_MODEL=max"
    ) else (
        set "CPU_MODEL=qemu64,+cx16,+popcnt,+ssse3,+sse4.1,+sse4.2"
    )
)

set "NETDEV=user,id=net0,hostfwd=tcp:127.0.0.1:2375-:2375,hostfwd=tcp:127.0.0.1:2222-:22"

REM Push the proxy environment into the guest's podman-api service.
REM Runs in the background; it waits for the forwarded SSH port itself.
if /I "%PROXY_ENABLED%"=="1" (
    start "" /b "%SCRIPTS_DIR%\configure_guest_proxy.bat"
)

REM ============================================================
:start_qemu
REM Start QEMU
REM ============================================================

echo.
echo ==========================================
echo          Dockless VM (Podman)
echo ==========================================
echo Accel      : %ACCEL%
echo RAM        : %RAM%
echo CPU        : %CPU%
echo Base disk  : %BASE_DISK%
echo Runtime    : %DISK%
echo QMP        : 127.0.0.1:%QMP_PORT%
echo API        : 127.0.0.1:2375  (QEMU hostfwd)
echo SSH        : 127.0.0.1:2222  (QEMU hostfwd)
echo Proxy      : %PROXY_ENABLED% %PROXY_SCHEME%://%PROXY_HOST%:%PROXY_PORT%
echo Log        : %VM_LOG%
echo ==========================================
echo.

REM Record the exact command line for debugging/tests.
> "%STATE_DIR%\qemu.cmdline" (
    echo REM %DATE% %TIME%
    echo "%QEMU%" -L "%QEMU_ROOT%" -machine %MACHINE_OPT% %ACCEL_OPT% -cpu %CPU_MODEL% -smp %CPU% -m %RAM% -kernel "%KERNEL_DIR%\vmlinuz-virt" -initrd "%KERNEL_DIR%\initramfs-virt" -append "root=/dev/vda rw rootfstype=ext4 console=ttyS0 net.ifnames=0 panic=1" -drive "file=%DISK%,if=virtio,format=qcow2" -netdev "%NETDEV%" -device "virtio-net-pci,netdev=net0" -qmp tcp:127.0.0.1:%QMP_PORT%,server,nowait -display none -serial "file:%VM_LOG%"
)

"%QEMU%" ^
    -L "%QEMU_ROOT%" ^
    -machine %MACHINE_OPT% ^
    %ACCEL_OPT% ^
    -cpu %CPU_MODEL% ^
    -smp %CPU% ^
    -m %RAM% ^
    -kernel "%KERNEL_DIR%\vmlinuz-virt" ^
    -initrd "%KERNEL_DIR%\initramfs-virt" ^
    -fw_cfg "name=opt/dockless/authorized_keys,file=%DATA_ROOT%\sshkeys_vm.pub" ^
    -append "root=/dev/vda rw rootfstype=ext4 console=ttyS0 net.ifnames=0 panic=1" ^
    -drive "file=%DISK%,if=virtio,format=qcow2" ^
    -netdev "%NETDEV%" ^
    -device "virtio-net-pci,netdev=net0" ^
    -qmp tcp:127.0.0.1:%QMP_PORT%,server,nowait ^
    -display none ^
    -serial "file:%VM_LOG%"

set "EXIT_CODE=%ERRORLEVEL%"

echo.
echo Dockless VM stopped.
echo Exit code: %EXIT_CODE%

exit /b %EXIT_CODE%


goto :eof
:make_pub
ssh-keygen -y -f "%DATA_ROOT%\sshkeys_vm" > "%DATA_ROOT%\sshkeys_vm.pub"
exit /b 0
exit /b 0

:make_key
ssh-keygen -q -t ed25519 -N "" -f "%DATA_ROOT%\sshkeys_vm"
exit /b %ERRORLEVEL%
