# Dockless security audit (2026-12-04 incremental)

## Trust boundaries

| Boundary | State | Evidence / notes |
|---|---|---|
| Windows hostfwd 2375 / 2222 / QMP 4445 | bound to 127.0.0.1 only | `qemu.cmdline` hostfwd entries; `Get-NetTCPConnection` |
| Guest Podman API | `0.0.0.0:2375` **inside the guest**; only reachable through QEMU user-net hostfwd | No Windows `0.0.0.0:2375` listener; no TAP, no firewall changes |
| Windows local-user isolation | **NOT provided** | loopback binding is not Windows account isolation; any local process can connect to 127.0.0.1:2375 |
| Podman API authentication | **NONE** | rootful Libpod/Docker-compatible TCP API is unauthenticated; treat it as high privilege |
| mTLS / SSH-tunneled API | not implemented | would require GUI `DockerClient`, cert lifecycle and Guest API changes; documented as a remaining limitation |
| Guest SSH | per-install ED25519 key via QEMU fw_cfg; no reusable password; `PasswordAuthentication no` | `guest-provision.sh`, `start_vm.bat`, `sshkeys_vm` no longer tracked |
| Proxy guestfwd | `10.0.2.100:17897` in guest → QEMU → `127.0.0.1:<port>` on Windows; no LAN listener | `proxy-tests.ps1`, no Mihomo LAN/allow-lan change |
| Proxy credentials | not supported/stored | config carries scheme/host/port only; no auth fields, no log output of secrets |

## Findings

1. **Unauthenticated rootful API (accepted limitation)**. Must not be exposed beyond loopback; GUI
   clients on the same Windows account boundary can reach it. Not a remote exposure.
2. **Previously tracked SSH key/password (fixed)**. Repository private key and fixed root password
   removed; per-install key generated at runtime in `%LOCALAPPDATA%\Dockless`, ACL restricted to the
   current user; public key injected through `-fw_cfg`.
3. **Proxy address leaking into containers (prevented)**. `containers.conf` sets `http_proxy=false`
   so the guest-only `10.0.2.100` address is not inherited by user containers.
4. **Upstream proxy availability (external)**. School Mihomo on 7890 accepts CONNECT but currently
   times out for Docker Hub; 7897 not listening. No host proxy configuration was changed.
