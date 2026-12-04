# Dockless architecture (Podman + QEMU TCG + per-user installer)

## Target topology

```text
Windows 10 / Windows 11
  │
  ├── Dockless GUI (C++ / Direct2D, per-user install)
  │     ├── DockerClient  ──HTTP──▶ 127.0.0.1:2375
  │     └── PortForwarder ──QMP───▶ 127.0.0.1:4445
  │
  ├── %LOCALAPPDATA%\Programs\Dockless        read-only app files
  ├── %LOCALAPPDATA%\Dockless\data\...        writable runtime state
  │
  └── QEMU (TCG, user-mode networking)
        hostfwd 127.0.0.1:2375 -> guest :2375  (Podman API)
        hostfwd 127.0.0.1:2222 -> guest :22    (SSH)
        hostfwd 127.0.0.1:<published> -> guest :<published>  (dynamic)
          │
          ▼
      Alpine Linux guest (kernel 6.18.66-0-virt)
        ├── DHCP on eth0 (QEMU user-net 10.0.2.15/24, gw 10.0.2.2, DNS 10.0.2.3)
        ├── Podman 5.8 rootful, overlay storage
        ├── podman-api OpenRC service
        │     podman system service --time=0 tcp:0.0.0.0:2375
        └── containers
```

No Docker Engine, no Docker Desktop, no Podman Desktop, no TAP driver, no
Hyper-V/WHPX, no WSL, no administrator rights.

## Per-user layout

| Path | Content | Writable |
|---|---|---|
| `%LOCALAPPDATA%\Programs\Dockless\` | exe, qemu, kernel, guest base image, scripts | yes (installer only) |
| `%LOCALAPPDATA%\Dockless\data\disks\alpine.qcow2` | qcow2 overlay backed by the base image | yes |
| `%LOCALAPPDATA%\Dockless\data\logs\vm_log.txt` | QEMU serial log | yes |
| `%LOCALAPPDATA%\Dockless\data\state\` | `qemu.cmdline`, `portforward.json`, `portforward.log` | yes |
| `%LOCALAPPDATA%\Dockless\config\config.xml` | per-user config (seeded from app defaults) | yes |

Portable mode: a `portable.mode` file next to `Dockless.exe` switches the
runtime root to `<app>\data`. The GUI and `start_vm.bat` use the same rule.

## Boot flow

1. GUI reads `config.xml` (app default + user override), creates data dirs.
2. GUI launches `scripts\start_vm.bat <ram> <cpu> <disk> <accel>`.
3. `start_vm.bat`:
   - creates a qcow2 overlay in `data\disks` backed by `guest\alpine.qcow2`
   - starts QEMU with `-accel tcg`, `-machine q35`, `-cpu max`
   - user-mode networking with fixed hostfwd 2375/2222
   - QMP on `127.0.0.1:4445` (never a LAN interface)
   - serial log to `data\logs\vm_log.txt`
4. Guest boots Alpine, DHCP via QEMU slirp, starts `podman-api`.
5. GUI polls the API every second; every 3rd tick it reconciles published
   container ports through the QMP `hostfwd_add` / `hostfwd_remove` commands.

## Port publishing (two network layers)

```text
Windows 127.0.0.1:18080
  │  QEMU user-mode hostfwd (added/removed at runtime)
  ▼
Guest :18080  (Podman publishes the container port on the guest)
  │  Podman netavark / iptables
  ▼
Container :80
```

`PortForwarder` reads `/v1.40/containers/json`, keeps `Ports` entries whose
`PublicPort != 0`, and diffs the desired rules against its active set:

- new container port → `hostfwd_add net0 tcp:127.0.0.1:<p>-:<p>`
- stopped/deleted container → `hostfwd_remove net0 tcp:127.0.0.1:<p>`
- QEMU restart → QMP reconnect clears the tracked set and re-adds everything
- TCP and UDP both use the same syntax with the protocol prefix

The QMP listener is bound to 127.0.0.1, and hostfwd rules always specify
`127.0.0.1` as the host address, so published ports are not visible on the
LAN.

## Why TCG

`-accel tcg` is set explicitly in `start_vm.bat` (not left to QEMU's default)
and does not require VT-x/AMD-V, WHPX, Hyper-V, VMP or drivers. WHPX is only
an optional opt-in via `config.xml` `<Accel>whpx</Accel>` or
`DOCKLESS_ACCEL=whpx`; it is never the default.

## Removed legacy pieces

- `gen-tap.ps1`, `uninstall-tap.ps1`, `driver\` TAP package: no longer
  installed or invoked.
- HKLM `DOCKER_HOST`, system PATH, hosts file, RUNASADMIN: removed from
  `installer.iss`.
- `192.168.100.2` guest access: replaced by `127.0.0.1` and QEMU hostfwd.
