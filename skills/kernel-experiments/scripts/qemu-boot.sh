#!/usr/bin/env bash
# qemu-boot.sh — Boot a Linux kernel in QEMU for development and testing.
#
# Usage:
#   ./qemu-boot.sh [OPTIONS]
#
# Options:
#   -k, --kernel PATH     Path to bzImage (default: ./bzImage)
#   -r, --rootfs PATH     Path to root filesystem image (default: ./rootfs.img)
#   -s, --share PATH      Host directory to share with guest via 9P virtfs
#   -m, --memory SIZE     Guest RAM (default: 512M)
#   -c, --cpus N          Number of vCPUs (default: 2)
#   -a, --append ARGS     Extra kernel command-line arguments
#   -n, --no-kvm          Disable KVM (force software emulation)
#   -p, --port PORT       Host port for SSH forwarding to guest port 22 (default: 2222)
#       --initrd PATH     Use an initramfs instead of a block device rootfs
#   -h, --help            Show this help message
#
# Examples:
#   # Minimal boot with defaults
#   ./qemu-boot.sh
#
#   # Boot with a custom kernel and shared directory
#   ./qemu-boot.sh -k ~/linux/arch/x86/boot/bzImage -r ~/rootfs.img -s ~/share
#
#   # Boot with extra memory and no KVM (e.g., inside a VM)
#   ./qemu-boot.sh -m 2G -c 4 --no-kvm
#
#   # Boot using an initramfs (no disk image required)
#   ./qemu-boot.sh -k bzImage --initrd initramfs.cpio.gz
#
# Inside the guest:
#   - Serial console output appears directly in this terminal
#   - Exit QEMU: type 'poweroff' inside the guest, or press Ctrl-A X
#   - If a share directory was provided, mount it with:
#       mount -t 9p hostshare /mnt -o trans=virtio,version=9p2000.L
#
# Requirements:
#   - qemu-system-x86_64 (package: qemu-system-x86 on Debian/Ubuntu)
#   - /dev/kvm readable/writable for KVM acceleration (add yourself to the kvm group)

set -euo pipefail

# ---------------------------------------------------------------------------
# Defaults
# ---------------------------------------------------------------------------
KERNEL="./bzImage"
ROOTFS="./rootfs.img"
SHARE_PATH=""
MEMORY="512M"
CPUS="2"
EXTRA_APPEND=""
FORCE_NO_KVM=false
SSH_PORT="2222"
INITRD=""

# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------
die() {
    echo "ERROR: $*" >&2
    exit 1
}

info() {
    echo "[qemu-boot] $*"
}

usage() {
    sed -n '2,/^# Requirements/p' "$0" | sed 's/^# \?//'
    exit 0
}

# ---------------------------------------------------------------------------
# Argument parsing
# ---------------------------------------------------------------------------
while [[ $# -gt 0 ]]; do
    case "$1" in
        -k|--kernel)
            KERNEL="${2:?'--kernel requires a path argument'}"
            shift 2
            ;;
        -r|--rootfs)
            ROOTFS="${2:?'--rootfs requires a path argument'}"
            shift 2
            ;;
        -s|--share)
            SHARE_PATH="${2:?'--share requires a directory path'}"
            shift 2
            ;;
        -m|--memory)
            MEMORY="${2:?'--memory requires a size argument (e.g. 512M, 2G)'}"
            shift 2
            ;;
        -c|--cpus)
            CPUS="${2:?'--cpus requires a number'}"
            shift 2
            ;;
        -a|--append)
            EXTRA_APPEND="${2:?'--append requires a string'}"
            shift 2
            ;;
        -n|--no-kvm)
            FORCE_NO_KVM=true
            shift
            ;;
        -p|--port)
            SSH_PORT="${2:?'--port requires a port number'}"
            shift 2
            ;;
        --initrd)
            INITRD="${2:?'--initrd requires a path argument'}"
            shift 2
            ;;
        -h|--help)
            usage
            ;;
        *)
            die "Unknown argument: $1 (use --help for usage)"
            ;;
    esac
done

# ---------------------------------------------------------------------------
# Validation
# ---------------------------------------------------------------------------
if ! command -v qemu-system-x86_64 &>/dev/null; then
    die "qemu-system-x86_64 not found. Install it with: apt install qemu-system-x86"
fi

if [[ ! -f "$KERNEL" ]]; then
    die "Kernel image not found: $KERNEL (use -k to specify a different path)"
fi

# When using an initramfs, no rootfs image is needed
USE_INITRD=false
if [[ -n "$INITRD" ]]; then
    USE_INITRD=true
    if [[ ! -f "$INITRD" ]]; then
        die "Initramfs not found: $INITRD"
    fi
    info "Using initramfs: $INITRD (no disk image required)"
else
    if [[ ! -f "$ROOTFS" ]]; then
        die "Root filesystem image not found: $ROOTFS (use -r to specify a path, or --initrd for an initramfs)"
    fi
fi

if [[ -n "$SHARE_PATH" && ! -d "$SHARE_PATH" ]]; then
    die "Share path is not a directory: $SHARE_PATH"
fi

# ---------------------------------------------------------------------------
# KVM detection
# ---------------------------------------------------------------------------
USE_KVM=false
KVM_FLAGS=()

if [[ "$FORCE_NO_KVM" == "true" ]]; then
    info "KVM disabled by --no-kvm flag (software emulation will be slower)"
else
    if [[ -e /dev/kvm ]]; then
        if [[ -r /dev/kvm && -w /dev/kvm ]]; then
            USE_KVM=true
            info "KVM available: using hardware acceleration"
        else
            info "WARNING: /dev/kvm exists but is not readable/writable."
            info "         Add yourself to the 'kvm' group: sudo usermod -aG kvm \$USER"
            info "         Falling back to software emulation (slow)"
        fi
    else
        info "KVM not available on this host (no /dev/kvm). Using software emulation."
        info "On macOS you can try: -machine accel=hvf (Apple Hypervisor.framework)"
    fi
fi

if [[ "$USE_KVM" == "true" ]]; then
    KVM_FLAGS=(-cpu host -enable-kvm)
else
    # Emulate a modern x86_64 CPU feature set without KVM
    KVM_FLAGS=(-cpu qemu64,+ssse3,+sse4.1,+sse4.2,+x2apic)
fi

# ---------------------------------------------------------------------------
# Kernel command line
# ---------------------------------------------------------------------------
# Base options:
#   console=ttyS0      — send kernel log to first serial port (our terminal)
#   nokaslr            — disable KASLR so /proc/kallsyms addresses are valid
#   panic=5            — reboot 5s after panic (avoids a hung VM)
#   oops=panic         — treat non-fatal oopses as panics so we see them
KERNEL_CMDLINE="console=ttyS0 nokaslr panic=5"

if [[ "$USE_INITRD" == "true" ]]; then
    KERNEL_CMDLINE="$KERNEL_CMDLINE root=/dev/ram0"
else
    KERNEL_CMDLINE="$KERNEL_CMDLINE root=/dev/sda rw"
fi

if [[ -n "$EXTRA_APPEND" ]]; then
    KERNEL_CMDLINE="$KERNEL_CMDLINE $EXTRA_APPEND"
fi

# ---------------------------------------------------------------------------
# Build the QEMU command
# ---------------------------------------------------------------------------
QEMU_CMD=(
    qemu-system-x86_64

    # Kernel and command line
    -kernel "$KERNEL"
    -append "$KERNEL_CMDLINE"

    # Display: no graphical window; serial port → terminal
    -nographic
    -serial stdio

    # Resources
    -m "$MEMORY"
    -smp "$CPUS"

    # Network: user-mode NAT with SSH port forwarding
    -netdev "user,id=net0,hostfwd=tcp:127.0.0.1:${SSH_PORT}-:22"
    -device virtio-net-pci,netdev=net0
)

# Append KVM or software emulation flags
QEMU_CMD+=("${KVM_FLAGS[@]}")

# Root filesystem (block device or initramfs)
if [[ "$USE_INITRD" == "true" ]]; then
    QEMU_CMD+=(-initrd "$INITRD")
else
    # Detect image format (qcow2 supports snapshots; raw does not)
    ROOTFS_FORMAT="raw"
    if command -v qemu-img &>/dev/null; then
        DETECTED=$(qemu-img info --output=json "$ROOTFS" 2>/dev/null \
                   | python3 -c "import sys,json; print(json.load(sys.stdin)['format'])" 2>/dev/null || true)
        if [[ -n "$DETECTED" ]]; then
            ROOTFS_FORMAT="$DETECTED"
        fi
    fi
    QEMU_CMD+=(-drive "file=${ROOTFS},format=${ROOTFS_FORMAT},if=virtio")
fi

# 9P host directory sharing (optional)
if [[ -n "$SHARE_PATH" ]]; then
    SHARE_ABS="$(cd "$SHARE_PATH" && pwd)"
    QEMU_CMD+=(
        -virtfs "local,path=${SHARE_ABS},mount_tag=hostshare,security_model=none,id=hostshare"
    )
fi

# ---------------------------------------------------------------------------
# Print summary and run
# ---------------------------------------------------------------------------
info "Starting QEMU kernel VM"
info "  Kernel:  $KERNEL"
if [[ "$USE_INITRD" == "true" ]]; then
    info "  Initrd:  $INITRD"
else
    info "  Rootfs:  $ROOTFS (format: ${ROOTFS_FORMAT})"
fi
info "  Memory:  $MEMORY"
info "  vCPUs:   $CPUS"
info "  KVM:     $USE_KVM"
if [[ -n "$SHARE_PATH" ]]; then
    info "  Share:   $SHARE_PATH → guest tag 'hostshare'"
    info "           Inside guest: mount -t 9p hostshare /mnt -o trans=virtio,version=9p2000.L"
fi
info "  SSH fwd: localhost:$SSH_PORT → guest:22"
info "  Cmdline: $KERNEL_CMDLINE"
info ""
info "Press Ctrl-A X to exit QEMU forcefully"
info "---"

exec "${QEMU_CMD[@]}"
