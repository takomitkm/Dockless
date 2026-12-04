# Podman ←→ Docker API compatibility checklist

Dockless' `DockerClient` keeps its class name but talks to **Podman's
Docker-compatible API** (base: Docker Engine API v1.40). This table is the
audit trail; status is only "verified" after a real request on the school
machine's Podman guest (see `tests/results/`).

| Area | Endpoint / call | Client code | Podman 5.8 compat expectation | Status |
|---|---|---|---|---|
| Ping | `GET /_ping` | `DockerClient::Ping` | returns `OK` | 已校机验证（_ping=OK） |
| Version | `GET /v1.40/version` | test script (`run-tests.ps1`) | JSON with `Version`, `ApiVersion` | 已校机验证 |
| Info | `GET /v1.40/info` | test script | JSON container/memory info | 已校机验证 |
| Container list | `GET /v1.40/containers/json?all=true` | `GetContainers`, `GetPortBindings` | compatible | 已校机验证 |
| Container inspect | used indirectly through list `Ports` | `GetPortBindings` | compatible | 已校机验证 |
| Create | `POST /v1.40/containers/create` | `RunImage` | compatible; `PortBindings`, `Binds`, `Env`, `RestartPolicy` supported | 已校机验证（api-compat.ps1） |
| Start | `POST /v1.40/containers/{id}/start` | `StartContainer` | 204/304 | 已校机验证 |
| Stop | `POST /v1.40/containers/{id}/stop` | `StopContainer` | 204/304 | 已校机验证 |
| Restart | `POST /v1.40/containers/{id}/restart` | `RestartContainer` | 204 | 已校机验证 |
| Delete | `DELETE /v1.40/containers/{id}?v=true&force=true` | `DeleteContainer` | 204 | 已校机验证 |
| Logs | `GET /v1.40/containers/{id}/logs` | `GetContainerLogs` | Docker-compatible logs stream | 已校机验证 |
| Image list | `GET /v1.40/images/json` | `GetImages` | compatible | 已校机验证（api-compat.ps1） |
| Image pull | `POST /v1.40/images/create?fromImage=&tag=` | `PullImage` | compatible; tag split client-side | 已校机验证 |
| Image delete | `DELETE /v1.40/images/{id}?force=` | `DeleteImage` | compatible | 已校机验证（api-compat.ps1） |
| Volume list | `GET /v1.40/volumes` | `GetVolumes` | compatible (`Volumes` array) | 已校机验证（api-compat.ps1） |
| Volume create | `POST /v1.40/volumes/create` | `CreateVolume` | compatible | 已校机验证（api-compat.ps1） |
| Volume delete | `DELETE /v1.40/volumes/{name}?force=true` | `DeleteVolume` | compatible | 已校机验证（api-compat.ps1） |
| Network list | `GET /v1.40/networks` | `GetNetworks` | compatible | 已校机验证（api-compat.ps1） |
| Network create | `POST /v1.40/networks/create` | `CreateNetwork` | compatible | 已校机验证（api-compat.ps1） |
| Network delete | `DELETE /v1.40/networks/{id}` | `DeleteNetwork` | compatible | 已校机验证（api-compat.ps1） |
| Restart policy (create) | `HostConfig.RestartPolicy` | `RunImage` | supported | 已校机验证 |
| Restart policy (update) | `POST /v1.40/containers/{id}/update` → fallback `POST /libpod/containers/{id}/update` | `ToggleAutostart` | compat shim may ignore `RestartPolicy`; libpod fallback returns the real result | 已校机验证 |
| Compose | not implemented in this codebase | — | N/A | N/A |

## Notes

- The client sends the `v1.40` path prefix explicitly. Podman's compatibility
  layer documents Docker API v1.40 as its base, so this avoids accidentally
  depending on a newer Docker-only endpoint.
- `ToggleAutostart` never reports success silently: if both the compat and
  libpod update calls fail, it logs both responses and returns false.
- `GetPortBindings` only considers containers whose `State` is `running`,
  so stopped containers never keep a Windows host port open.
- Podman rootful API is high-privilege inside the guest. The API is reachable
  only through QEMU's hostfwd on `127.0.0.1`; nothing binds a LAN address.
- No Docker Engine or Docker Desktop is installed anywhere in this design.
