# Expected results — Dockless school-machine suite

Each item lists the exact evidence the runner checks. Any mismatch is a
failure, not a warning.

## A. Environment

- `qemu-system-x86_64.exe --version` prints `QEMU emulator version 11.1.0`
  (or the version placed in `-QemuDir`).
- `qemu.cmdline` contains `-accel tcg` and does **not** contain `-accel whpx`.
- `qemu.cmdline` contains both `hostfwd=tcp:127.0.0.1:2375-:2375` and
  `hostfwd=tcp:127.0.0.1:2222-:22`.
- Guest kernel: `uname -r` = `6.18.66-0-virt`.

## B. Guest network

- `ip -4 addr show eth0` contains `10.0.2.15/24` (QEMU slirp DHCP).
- `cat /etc/resolv.conf` contains at least one `nameserver`.
- `wget -qO- https://example.com` returns `Example Domain`.
  (DNS + TCP + TLS all work; a plain ping is not accepted as evidence.)

## C. Podman API from Windows

- `curl.exe http://127.0.0.1:2375/_ping` returns `OK` with exit code 0.
- `curl.exe http://127.0.0.1:2375/v1.40/version` returns JSON containing
  `Version` and `ApiVersion`.
- `curl.exe http://127.0.0.1:2375/v1.40/info` returns JSON containing
  `Containers` or `MemTotal`.

## D. Podman containers (inside guest)

- `podman info` shows architecture `x86_64` and storage driver `overlay`.
- `podman run --rm busybox uname -a` exits 0 and prints `Linux`.
- `podman run --rm busybox sh -c 'nslookup example.com'` resolves.
- `podman run --rm busybox sh -c 'wget -qO- https://example.com'` prints
  `Example Domain` (if the busybox image lacks TLS, record the exact error
  and fall back to `curl` — do not mark it pass).

## E. Port publishing

- `podman run -d --name dockless-net-test -p 18080:80 <web-image>` succeeds.
  NOTE: on the school network Docker Hub is unreachable (`registry-1.docker.io`
  times out); the suite builds `localhost/nginx-local` from `quay.io/libpod/alpine`
  and uses that instead of `nginx:alpine`. The forwarding assertion is the same.
- `curl.exe http://127.0.0.1:18080/` contains `Welcome to nginx`.
- `podman inspect` shows `18080/tcp` in `NetworkSettings.Ports`.
- After `podman stop` + `podman rm`, the Windows port refuses connections.

## F. Dynamic hostfwd

- `qmp_hostfwd.py -Add -Proto tcp -HostPort 18081 -GuestPort 18081` exits 0.
- The container published on 18081 is reachable at `127.0.0.1:18081`.
- `qmp_hostfwd.py -Remove -Proto tcp -HostPort 18081` exits 0 and the port
  stops responding.
- UDP: `hostfwd_add`/`hostfwd_remove` with `-Proto udp` both exit 0 (guest
  listener optional; the QEMU rule itself must be accepted).

## G. VM restart

- `qmp_hostfwd.py -Powerdown` stops the QEMU process within 60 s.
- After restarting, `/_ping` returns `OK` again.
- A container created with `--restart always` is running again.
- Re-adding the hostfwd rule makes `127.0.0.1:18080` serve nginx again.

## H. GUI regression (interactive desktop)

- Dockless.exe starts non-elevated and shows `VM: Running` / `Docker:
  Connected`.
- Containers / Images / Volumes / Networks lists populate.
- Pull, create, start, stop, restart, delete, logs and volume/network
  actions each show the real API result (no silent success).
- SSH shutdown (QMP or `poweroff_vm.bat`) stops the VM; restart works.
- GUI exit does not leave an orphan qemu process.
