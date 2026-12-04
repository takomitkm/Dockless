# GUI regression checklist (school machine, non-elevated)

Run `Dockless.exe` from the built/staged layout. Do not use "Run as
administrator". Record PASS/FAIL for each row in a copy of this file.

| # | Action | Expected |
|---|---|---|
| 1 | Launch Dockless.exe | window opens, no UAC prompt |
| 2 | VM auto-start | status bar shows `VM: Running`, then `Docker: Connected` |
| 3 | Sidebar → Containers | list shows `dockless-net-test` when present |
| 4 | Sidebar → Images | `nginx:alpine`, `busybox` listed with sizes |
| 5 | Pull image | enter `alpine:latest`, pull succeeds, image appears |
| 6 | Run image | create container with port `18082:80`, container starts |
| 7 | Container stop/start/restart | each action changes state in the list |
| 8 | Container logs | logs view returns container output |
| 9 | Delete container | removed from list; Windows 127.0.0.1:18082 stops responding |
| 10 | Volumes | create + delete a volume |
| 11 | Networks | create + delete a network |
| 12 | Tray → Restart VM | VM restarts, API reconnects, containers with restart=always return |
| 13 | Tray → Stop VM / SSH shutdown | VM powers off, qemu process exits |
| 14 | Exit | no orphan qemu-system-x86_64 process remains |

If a row fails, record the exact request (method, path, body) and the
response body/status from `docker_debug.txt` / `tests/results`.
