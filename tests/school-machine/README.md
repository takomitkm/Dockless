# Dockless school-machine tests

Runs QEMU (TCG) + Alpine guest + Podman integration tests on the school
machine. Everything here is per-user: no admin, no TAP driver, no WSL,
no Hyper-V, no WHPX, no Docker Desktop, no Podman Desktop.

## Layout

```
tests/school-machine/
  run-tests.ps1            one-command runner (writes tests/results/)
  guest-provision.sh       guest provisioning script (also lives in guest/)
  verify-host-network.ps1  Windows-side network assertions
  run-d-to-h.ps1           D-H suite (SSH/Podman/ports/restart), timeout-guarded
  api-compat.ps1           Docker-compatible API checks (17 endpoints)
  gui-portforward-test.ps1 GUI + PortForwarder integration
  portable-smoke.ps1       Portable ZIP smoke test
  qmp_hostfwd.py           QMP hostfwd helper
  expected-results.md      what must be true after each test
```

## Prerequisites (school machine, current user)

- `D:\yzd\ic\QEMU-Portable\gui-src\qemu\qemu-system-x86_64.exe` (QEMU 11.1.0)
- `D:\yzd\ic\QEMU-Portable\gui-src\qemu\qemu-img.exe`
- OpenSSH client (`ssh.exe`, ships with Windows)
- `curl.exe` (ships with Windows)
- Python 3.x (for the QMP helper)
- Space on `D:\yzd` (~3 GB for the image + VM disk)

Nothing is installed and nothing is elevated.

## Usage

```powershell
# Build the guest image (one time, ~15 min under TCG-less WSL or native)
pwsh -File tests/school-machine\run-tests.ps1 -BuildImage

# Full suite
pwsh -File tests/school-machine\run-tests.ps1

# Only host-side checks
pwsh -File tests/school-machine\run-tests.ps1 -HostOnly
```

Results are written to `tests/results/` (machine + date stamped).
Every section prints PASS/FAIL with the evidence line.

## What is verified

| # | Test | Evidence |
|---|------|----------|
| A | QEMU version, TCG actually used (no WHPX) | `qemu --version`, `-accel tcg` in qemu.cmdline |
| B | Guest boots, DHCP, DNS, HTTPS | guest `ip addr`, `wget https://example.com` |
| C | Podman API reachable from Windows 127.0.0.1:2375 | `curl http://127.0.0.1:2375/_ping` |
| D | Podman containers run | `podman run --rm busybox uname -a` |
| E | Port forwarding | `curl http://127.0.0.1:18080/` returns Nginx |
| F | Dynamic hostfwd add/remove | portforward.json + QMP monitor output |
| G | VM restart restores forwarding | re-run E after `powerdown` + start |
| H | GUI regression | `gui-portforward-test.ps1` verifies process/window/PortForwarder; menu clicks follow `gui-checklist.md` |

Docker Engine is never used. Podman is the only engine in the guest.

## Extra tests

- `extra-network-tests.ps1`: container DNS (`nslookup`), container HTTPS (`wget`),
  port conflicts (Podman + QEMU hostfwd) and cgroups version.
- `gui-menu-regression.ps1`: menu-level GUI regression driven with real window
  messages (`PostMessage`) against the built binary; tray commands use the same
  C++ handlers via `WM_APP+100` (native tray popup needs an interactive desktop).
- `gui-portforward-test.ps1`: GUI + live PortForwarder reconciliation.
- `portable-smoke.ps1`: Portable ZIP extraction and launch.
