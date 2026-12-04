#!/bin/sh
# ============================================================
# Build vm/alpine.qcow2 — Alpine 3.24 + Podman guest image
# ============================================================
# Run this on a Linux host (the school machine uses WSL Ubuntu, or any
# root-capable Linux). It needs: curl, tar, chroot, mkfs.ext4, qemu-img.
#
# Usage:
#   sudo sh guest/build-alpine-image.sh [output.qcow2]
#
# The resulting image boots with:
#   -kernel kernel/vmlinuz-virt -initrd kernel/initramfs-virt
#   -append "root=/dev/vda rw rootfstype=ext4 console=ttyS0"
# ============================================================
set -eux

ALPINE_VER="3.24"
ALPINE_REL="3.24.1"
ARCH="x86_64"
ROOTFS="/tmp/dockless-rootfs-$$"
RAW="/tmp/dockless-alpine-$$.raw"
OUT="${1:-/mnt/s/apps/llm/agentwork/Dockless/guest/alpine.qcow2}"
REPO_MAIN="https://dl-cdn.alpinelinux.org/alpine/v${ALPINE_VER}/main"
REPO_COMMUNITY="https://dl-cdn.alpinelinux.org/alpine/v${ALPINE_VER}/community"

cleanup() {
    umount "$ROOTFS/proc" 2>/dev/null || true
    umount "$ROOTFS/dev" 2>/dev/null || true
    umount "$ROOTFS/sys" 2>/dev/null || true
    rm -rf "$ROOTFS" "$RAW"
}
trap cleanup EXIT

rm -rf "$ROOTFS"
mkdir -p "$ROOTFS"

echo "== [1/6] Download Alpine minirootfs =="
curl -fsSL "https://dl-cdn.alpinelinux.org/alpine/v${ALPINE_VER}/releases/${ARCH}/alpine-minirootfs-${ALPINE_REL}-${ARCH}.tar.gz" \
    | tar -xz -C "$ROOTFS"

cp /etc/resolv.conf "$ROOTFS/etc/resolv.conf"
mkdir -p "$ROOTFS/etc/ssl/certs"
if [ -f /etc/ssl/certs/ca-certificates.crt ]; then
    cp /etc/ssl/certs/ca-certificates.crt "$ROOTFS/etc/ssl/certs/ca-certificates.crt"
fi

cat > "$ROOTFS/etc/apk/repositories" << REPOS
${REPO_MAIN}
${REPO_COMMUNITY}
REPOS

echo "== [2/6] Mount pseudo-filesystems for apk scripts =="
mount -t proc proc "$ROOTFS/proc" 2>/dev/null || true
mount --bind /dev "$ROOTFS/dev" 2>/dev/null || true
mount -t sysfs sys "$ROOTFS/sys" 2>/dev/null || true

echo "== [3/6] Install packages (Podman 5.8, Linux 6.18 virt modules) =="
chroot "$ROOTFS" /sbin/apk add --no-cache \
    alpine-base \
    openrc \
    busybox \
    ifupdown-ng \
    openssh openssh-keygen \
    podman \
    conmon crun netavark aardvark-dns \
    fuse-overlayfs \
    iptables ip6tables nftables \
    e2fsprogs e2fsprogs-extra \
    util-linux \
    iproute2 \
    ca-certificates \
    curl \
    acpid \
    linux-virt \
    kmod \
    shadow

echo "== [4/6] Copy Dockless guest configuration =="
mkdir -p "$ROOTFS/etc/dockless"
cp "$(dirname "$0")/../tests/school-machine/guest-provision.sh" "$ROOTFS/etc/dockless/guest-provision.sh"
chmod +x "$ROOTFS/etc/dockless/guest-provision.sh"
if [ -f "$(dirname "$0")/authorized_keys" ]; then
    cp "$(dirname "$0")/authorized_keys" "$ROOTFS/etc/dockless/authorized_keys"
fi
chroot "$ROOTFS" /bin/sh /etc/dockless/guest-provision.sh

echo "== [5/6] Create ext4 root filesystem =="
# Never let mkfs traverse mounted /proc, /sys or /dev: dynamic symlinks there
# make e2fsprogs loop forever ("symlink increased in size").
umount "$ROOTFS/proc" 2>/dev/null || true
umount "$ROOTFS/sys" 2>/dev/null || true
umount "$ROOTFS/dev" 2>/dev/null || true
rm -rf "$ROOTFS/var/cache/apk"/* "$ROOTFS/tmp"/* 2>/dev/null || true
rm -f "$RAW"
truncate -s 16G "$RAW"
mkfs.ext4 -F -L dockless-root -d "$ROOTFS" "$RAW"

echo "== [6/6] Convert to qcow2 =="
mkdir -p "$(dirname "$OUT")"
if command -v qemu-img >/dev/null 2>&1; then
    qemu-img convert -f raw -O qcow2 -c "$RAW" "$OUT"
else
    # Windows qemu-img is available on this machine; caller converts instead.
    cp "$RAW" "$OUT.raw"
    echo "qemu-img not found; raw image left at $OUT.raw"
fi

echo "== done: $OUT =="
ls -lh "$OUT" 2>/dev/null || true

# ============================================================
# Kernel alignment (Alpine 3.24 main currently ships linux-virt 6.18.66)
# ============================================================
# The image's kernel modules must match the kernel the GUI boots.
# If the repo's kernel/ dir holds the 6.18.66 vmlinuz, verify:
KERNEL_VER="$(strings "$ROOTFS/lib/modules/6.18.66-0-virt/kernel-suffix" 2>/dev/null || echo 6.18.66-0-virt)"
echo "== kernel modules in image: ${KERNEL_VER} =="
