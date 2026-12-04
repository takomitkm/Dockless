#!/bin/sh
# ============================================================
# Dockless Alpine guest provisioning
# ============================================================
# This script is safe to run twice. It is used in two ways:
#   1. inside a chroot while building vm/alpine.qcow2 (school machine or WSL)
#   2. inside a live guest over SSH:  sh guest-provision.sh
#
# It configures:
#   * DHCP networking on eth0 (QEMU user-mode networking provides DHCP)
#   * OpenSSH with root key-only login on port 22
#   * Podman 5.x in rootful mode with the overlay storage driver
#   * podman-api OpenRC service:
#       podman system service --time=0 tcp:0.0.0.0:2375
#     (reachable from Windows only through the QEMU hostfwd bound to 127.0.0.1)
# ============================================================
set -eu

echo "== Dockless guest provisioning =="

# ---------- host identity ----------
echo dockless > /etc/hostname
cat > /etc/hosts << 'HOSTS'
127.0.0.1   localhost
127.0.1.1   dockless
::1         localhost
HOSTS

# ---------- DHCP networking (QEMU user-mode) ----------
mkdir -p /etc/network
cat > /etc/network/interfaces << 'IFACES'
auto lo
iface lo inet loopback

auto eth0
iface eth0 inet dhcp
IFACES

# udhcpc is provided by busybox; ifupdown-ng's dhcp executor uses it.
if ! command -v udhcpc >/dev/null 2>&1; then
    echo "WARN: udhcpc not found" >&2
fi

# ---------- SSH ----------
mkdir -p /root/.ssh /etc/ssh
chmod 700 /root/.ssh
if [ -f /etc/dockless/authorized_keys ]; then
    cp /etc/dockless/authorized_keys /root/.ssh/authorized_keys
    chmod 600 /root/.ssh/authorized_keys
fi
cat > /etc/ssh/sshd_config << 'SSHD'
Port 22
PermitRootLogin prohibit-password
PasswordAuthentication no
PubkeyAuthentication yes
PermitEmptyPasswords no
UseDNS no
X11Forwarding no
AllowTcpForwarding yes
Subsystem sftp /usr/lib/ssh/sftp-server
SSHD

# ---------- Podman storage (rootful, overlay) ----------
mkdir -p /etc/containers /var/lib/containers/storage /run/containers/storage
cat > /etc/containers/storage.conf << 'STORAGE'
[storage]
driver = "overlay"
runroot = "/run/containers/storage"
graphroot = "/var/lib/containers/storage"

STORAGE
# Rootful Podman uses the kernel overlay driver directly. Do NOT configure
# fuse-overlayfs: QEMU guests do not have /dev/fuse, and containers/storage
# would otherwise prefer the fuse helper and fail every container mount.

# ---------- Podman API service ----------
cat > /etc/init.d/podman-api << 'SERVICE'
#!/sbin/openrc-run

name="podman-api"
description="Podman Docker-compatible API service"
command="/usr/bin/podman"
command_args="system service --time=0 tcp:0.0.0.0:2375"
command_user="root"
command_background="yes"
pidfile="/run/podman-api.pid"

depend() {
    need net
    after firewall
}
SERVICE
chmod +x /etc/init.d/podman-api

# ---------- OpenRC services ----------
rc-update add networking boot 2>/dev/null || true
rc-update add sshd default 2>/dev/null || true
rc-update add podman-api default 2>/dev/null || true
rc-update add acpid default 2>/dev/null || true
rc-update add cgroups boot 2>/dev/null || true
rc-update add local default 2>/dev/null || true

# ---------- root account ----------
# Key-only login. Do NOT use passwd -l: OpenSSH treats "!"/"*" as a locked
# account and rejects public-key auth too. Set a local-only password instead;
# PasswordAuthentication stays disabled, so keys are the only way in.
echo 'root:DocklessVM!2026' | chpasswd

# ---------- first-boot Podman readiness ----------
cat > /etc/local.d/dockless-restart.start << 'LOCAL'
#!/bin/sh
# Re-start containers that carry a restart=always policy. Podman's
# podman-restart.service is systemd-only; Alpine uses OpenRC, so do it here.
sleep 3
for c in $(podman ps -aq); do
    policy=$(podman inspect --format '{{.HostConfig.RestartPolicy.Name}}' "$c" 2>/dev/null)
    if [ "$policy" = "always" ]; then
        podman start "$c" >/dev/null 2>&1 || true
    fi
done
LOCAL
chmod +x /etc/local.d/dockless-restart.start

cat > /etc/local.d/dockless-podman.start << 'LOCAL'
#!/bin/sh
# Wait until the Podman API socket is up, then log readiness.
for i in $(seq 1 60); do
    if podman info >/dev/null 2>&1; then
        echo "dockless: podman ready" > /dev/console
        exit 0
    fi
    sleep 2
done
echo "dockless: podman did not become ready" > /dev/console
LOCAL
chmod +x /etc/local.d/dockless-podman.start

echo "== provisioning complete =="
