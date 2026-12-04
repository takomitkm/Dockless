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
</Configuration>
```

`tcg` is the default accelerator. `whpx` is an optional opt-in and is never
required.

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

## Status

Dockless is experimental. The architecture, VM image and client are subject
to change. Do not use it for production workloads yet.

## License

See [LICENSE](LICENSE).
