#!/usr/bin/env python3
"""Dockless development launcher.

Runs the same QEMU command as scripts/start_vm.bat, for development use.
Default accelerator is TCG. No TAP, no admin.
"""
import argparse
import os
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent
QEMU_ROOT = ROOT / "bin" / "qemu"
QEMU = QEMU_ROOT / "qemu-system-x86_64.exe"
QEMU_IMG = QEMU_ROOT / "qemu-img.exe"
KERNEL = ROOT / "kernel"
GUEST = ROOT / "guest"

DATA_ROOT = Path(os.environ.get("LOCALAPPDATA", str(ROOT))) / "Dockless"
DISK_DIR = DATA_ROOT / "data" / "disks"
LOG_DIR = DATA_ROOT / "data" / "logs"
STATE_DIR = DATA_ROOT / "data" / "state"

parser = argparse.ArgumentParser()
parser.add_argument("--ram", default="2G")
parser.add_argument("--cpu", default="2")
parser.add_argument("--accel", default=os.environ.get("DOCKLESS_ACCEL", "tcg"))
parser.add_argument("--qmp-port", type=int, default=4445)
args = parser.parse_args()

DISK_DIR.mkdir(parents=True, exist_ok=True)
LOG_DIR.mkdir(parents=True, exist_ok=True)
STATE_DIR.mkdir(parents=True, exist_ok=True)

base_disk = GUEST / "alpine.qcow2"
disk = DISK_DIR / "alpine.qcow2"
if not disk.exists():
    print("Creating qcow2 overlay from base image...")
    subprocess.run([str(QEMU_IMG), "create", "-f", "qcow2", "-F", "qcow2",
                    "-b", str(base_disk), str(disk)], check=True)

if not QEMU.exists():
    sys.exit(f"QEMU not found: {QEMU}")
if not base_disk.exists():
    sys.exit(f"Guest image not found: {base_disk}")

cmd = [
    str(QEMU),
    "-L", str(QEMU_ROOT),
    "-machine", "q35",
    "-accel", args.accel,
    "-cpu", "max" if args.accel == "tcg" else "qemu64,+cx16,+popcnt,+ssse3,+sse4.1,+sse4.2",
    "-smp", str(args.cpu),
    "-m", args.ram,
    "-kernel", str(KERNEL / "vmlinuz-virt"),
    "-initrd", str(KERNEL / "initramfs-virt"),
    "-append", "root=/dev/vda rw rootfstype=ext4 console=ttyS0 net.ifnames=0 panic=1",
    "-drive", f"file={disk},if=virtio,format=qcow2",
    "-netdev", "user,id=net0,hostfwd=tcp:127.0.0.1:2375-:2375,hostfwd=tcp:127.0.0.1:2222-:22",
    "-device", "virtio-net-pci,netdev=net0",
    "-qmp", f"tcp:127.0.0.1:{args.qmp_port},server,nowait",
    "-display", "none",
    "-serial", f"file:{LOG_DIR / 'vm_log.txt'}",
]

print("Starting Dockless VM (Podman)...")
print(" ".join(cmd))
subprocess.run(cmd)
