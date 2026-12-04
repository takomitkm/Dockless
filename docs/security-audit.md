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
| Proxy via QEMU user-net gateway | guest reaches `10.0.2.2:<port>` (QEMU slirp gateway maps to host loopback); no guestfwd, no LAN listener | `proxy-tests.ps1`, no Mihomo LAN/allow-lan change |
| Proxy credentials | not supported/stored | config carries scheme/host/port only; no auth fields, no log output of secrets |

## Findings

1. **Unauthenticated rootful API (accepted limitation)**. Must not be exposed beyond loopback; GUI
   clients on the same Windows account boundary can reach it. Not a remote exposure.
2. **Previously tracked SSH key/password (fixed)**. Repository private key and fixed root password
   removed; per-install key generated at runtime in `%LOCALAPPDATA%\Dockless`, ACL restricted to the
   current user; public key injected through `-fw_cfg`.
3. **Proxy address leaking into containers (prevented)**. `containers.conf` sets `http_proxy=false`
   so the guest-only `10.0.2.2` proxy address is not inherited by user containers; only the Podman
   engine/API processes get proxy env (via `/etc/conf.d/podman-api` and `[engine] env`).
4. **Upstream proxy availability (external)**. The school Mihomo on 7890 reaches Docker Hub after
   selecting a working upstream node (the user's "美国高速05" CTCU node); 7897 is not listening.
   No host proxy configuration or firewall rule was changed by Dockless.
