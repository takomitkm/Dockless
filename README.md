Windows 原生 GUI → Podman API → Guest Podman
no vnc no podman machine

发现qcw能满足我的无uac需求，不再维护

# Dockless

> **A lightweight, no-admin container environment for Windows, powered by QEMU + Podman.**

Dockless runs containers inside a minimal Alpine Linux VM. The Windows GUI talks
to Podman through its Docker-compatible API. No Docker Engine, no Docker Desktop,
no TAP driver, no administrator rights.

## Architecture

```text
Windows 10 / 11 (per-user install, no UAC)
  │
  ├── Dockless GUI
  │
  ├── %LOCALAPPDATA%\Programs\Dockless      application files
  ├── %LOCALAPPDATA%\Dockless\data\...      VM disk / logs / state
  │
  └── QEMU (TCG, user-mode networking)
        hostfwd 127.0.0.1:2375 -> guest :2375   Podman API
        hostfwd 127.0.0.1:2222 -> guest :22     SSH
        hostfwd 127.0.0.1:<port> -> guest :<port>  published container ports
          │
          ▼
      Alpine Linux Guest
        ├── Kernel 6.18.66-0-virt
        ├── Podman 5.8 (rootful, overlay storage)
        ├── podman-api: podman system service --time=0 tcp:0.0.0.0:2375
        └── Containers
```

See [docs/architecture.md](docs/architecture.md) for details.

## Features

* [x] Minimal Alpine VM, QEMU TCG (no hardware virtualization required)
* [x] QEMU user-mode networking; no TAP adapter and no Windows NAT setup
* [x] Podman rootful engine with Docker-compatible API
* [x] Per-user GUI installer (`PrivilegesRequired=lowest`, no UAC)
* [x] Portable ZIP with the identical runtime layout
* [x] Container / image / volume / network management
* [x] Dynamic container port publishing through QEMU hostfwd
* [x] VM status, logs, graceful shutdown
* [x] SSH access on `127.0.0.1:2222`
* [x] Optional host HTTP proxy for image pulls (guest reaches it at `10.0.2.2:<port>` via QEMU user-mode gateway; no guestfwd, no LAN listener)

## Quick start (one-click usage)

1. Install with `Dockless_Setup.exe` (normal user, no UAC), or unzip
   `Dockless_Portable.zip` and run `Dockless.exe`.
2. Launch Dockless. It boots the Alpine VM automatically on first use (TCG,
   ~15–30 s). The status bar shows `VM: Running` and the API ping returning OK
   when ready — the first pull may take longer.
3. Use the GUI: **Images → Pull** to fetch an image, then **Run** to create a
   container with published ports; **Containers / Volumes / Networks** tabs
   manage the rest. The VM can be stopped/restarted from the tray or status bar.
4. If your network needs an HTTP proxy to reach Docker Hub, enable it in
   `config.xml` (see Configuration). The guest then pulls through
   `http://10.0.2.2:<port>` on the host; containers themselves do **not**
   inherit the proxy.

## Install

### GUI installer

Run `Dockless_Setup.exe` as a normal user. It installs to
`%LOCALAPPDATA%\Programs\Dockless` and creates shortcuts in the current user's
Start Menu / Desktop. There is **no UAC prompt**.

### Portable ZIP

Extract `Dockless_Portable.zip`, then run `Dockless.exe` from the extracted
folder. A `portable.mode` marker keeps all VM data under `<folder>\data`.

### Requirements

* Windows 10 / Windows 11 x64
* ~2 GB free disk space for the guest disk (qcow2 grows on demand)
* No administrator rights, no hardware virtualization, no drivers

## Configuration

`config.xml` (app default) and `%LOCALAPPDATA%\Dockless\config\config.xml`
(per-user override):

```xml
<Configuration>
  <Docker>
    <Endpoint>http://127.0.0.1:2375</Endpoint>
  </Docker>
  <Vm>
    <Ram>2G</Ram>
    <Cpu>2</Cpu>
    <Vmdksize>16G</Vmdksize>
    <Accel>tcg</Accel>
    <QmpPort>4445</QmpPort>
  </Vm>
  <Proxy>
    <!-- Set Enabled to true if the host needs an HTTP proxy to reach registries.
         Host/Port are the Windows-side loopback proxy; the guest always uses
         http://10.0.2.2:<Port> (QEMU user-net gateway). -->
    <Enabled>false</Enabled>
    <Scheme>http</Scheme>
    <Host>127.0.0.1</Host>
    <Port>7890</Port>
  </Proxy>
</Configuration>
```

`tcg` is the default accelerator and the only one that works on every
machine — it needs no VT-x/AMD-V, no Hyper-V and no nested virtualization.

`<Accel>` also accepts:

| Value | Behaviour |
|---|---|
| `tcg` | Pure software emulation. Works everywhere, but slower. **Default.** |
| `whpx` | Windows Hypervisor Platform. Needs Hyper-V *and* nested virtualization; fails on hosts without them. |
| `auto` | Prefer `whpx`, fall back to `tcg` when it is unavailable (QEMU's `accel=whpx:tcg` chain). One install then works on both kinds of host. |

Use `auto` when you ship the same build to mixed hardware and want the
fastest path where it exists. The fallback is not silent: QEMU prints
`falling back to tcg` on startup, and the VM log keeps the message.

## Development

```powershell
# Build with MSVC (school machine has BuildTools at D:\BuildTools)
pwsh -File tests/build-school.ps1 -RepoRoot . -Out .\build-out

# Package installer + portable ZIP (requires Inno Setup ISCC)
pwsh -File scripts/package.ps1 -Iscc <path-to-ISCC.exe>

# School-machine QEMU + Podman integration suite
pwsh -File tests/school-machine/run-tests.ps1 -BuildImage
```

The guest image is built by `guest/build-alpine-image.sh` (Alpine minirootfs
3.24 + Podman 5.8 + linux-virt 6.18.66).

## Status / known limitations

Dockless is experimental. The architecture, VM image and client are subject
to change. Do not use it for production workloads yet.

Verified on the school machine (non-elevated, QEMU TCG): installer, portable
ZIP, API compatibility, container lifecycle (stop/start/restart/delete),
published-port reachability, dynamic QMP hostfwd, UDP forwarding, Docker Hub
pulls (CLI / API / GUI) and GUI menu regression — see `tests/results/*.txt`.

Known limits / not verified:

* Linux containers only (Alpine guest, kernel `6.18.66-0-virt`); no Windows
  containers, no non-amd64 architectures (no binfmt), no GPU / device passthrough.
* Default VM is 2 GB RAM / 16 GB qcow2 (grows on demand); TCG is slower than
  hardware-accelerated virtualization.
* The Docker-compatible API is **unauthenticated** and bound to
  `127.0.0.1:2375` — any local process can reach it. Do not port-forward it
  beyond loopback. See `docs/security-audit.md`.
* Hardware virtualization disabled (no VT-x/AMD-V at BIOS) was not separately
  re-tested; TCG was used throughout but on a machine with virtualization available.
* If the host proxy uses a selector node, a dead upstream can make image pulls
  time out even though the proxy port is open; verify the host proxy with a
  direct `curl -x http://127.0.0.1:<port> https://registry-1.docker.io/v2/`
  (HTTP 401 = reachable) before blaming Dockless.
* The installer on the current development machine is blocked by local
  security policy; the same installer succeeded on the school machine.

## License

See [LICENSE](LICENSE).
