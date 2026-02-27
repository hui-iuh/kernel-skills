#!/usr/bin/env bash
# build-module.sh — Build an out-of-tree Linux kernel module.
#
# Usage:
#   ./build-module.sh [OPTIONS] [MODULE_DIR]
#
# Arguments:
#   MODULE_DIR    Directory containing the module source and Makefile.
#                 Defaults to the current directory.
#
# Options:
#   -k, --kdir PATH      Path to the kernel build tree.
#                        Defaults to /lib/modules/$(uname -r)/build
#                        (the headers for the currently running kernel).
#   -j, --jobs N         Number of parallel build jobs (default: number of CPUs).
#   -a, --arch ARCH      Target architecture for cross-compilation (e.g. arm64).
#   -x, --cross PREFIX   Cross-compiler prefix (e.g. aarch64-linux-gnu-).
#   -c, --clean          Run 'make clean' before building.
#   -i, --install        Run 'make modules_install' after a successful build
#                        and then run 'depmod -a'.
#   -v, --verbose        Pass V=1 to make (verbose build output).
#   -h, --help           Show this help message.
#
# Examples:
#   # Build module in the current directory against the running kernel
#   ./build-module.sh
#
#   # Build a module in ~/src/my_module against a custom kernel tree
#   ./build-module.sh -k ~/linux ~/src/my_module
#
#   # Cross-compile for ARM64
#   ./build-module.sh -a arm64 -x aarch64-linux-gnu- -k /path/to/arm64-kernel .
#
#   # Clean, then build with verbose output
#   ./build-module.sh --clean --verbose
#
# The Makefile in MODULE_DIR must follow the standard out-of-tree module
# convention and accept KDIR and M variables:
#
#   obj-m += my_module.o
#   KDIR ?= /lib/modules/$(shell uname -r)/build
#   all:
#       make -C $(KDIR) M=$(PWD) modules
#   clean:
#       make -C $(KDIR) M=$(PWD) clean

set -euo pipefail

# ---------------------------------------------------------------------------
# Defaults
# ---------------------------------------------------------------------------
MODULE_DIR=""
KDIR=""
JOBS="$(nproc 2>/dev/null || echo 4)"
ARCH=""
CROSS_COMPILE=""
DO_CLEAN=false
DO_INSTALL=false
VERBOSE=false

# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------
die() {
    echo "ERROR: $*" >&2
    exit 1
}

info() {
    echo "[build-module] $*"
}

usage() {
    sed -n '2,/^# The Makefile/p' "$0" | sed 's/^# \?//'
    exit 0
}

# ---------------------------------------------------------------------------
# Argument parsing
# ---------------------------------------------------------------------------
while [[ $# -gt 0 ]]; do
    case "$1" in
        -k|--kdir)
            KDIR="${2:?'--kdir requires a path argument'}"
            shift 2
            ;;
        -j|--jobs)
            JOBS="${2:?'--jobs requires a number'}"
            shift 2
            ;;
        -a|--arch)
            ARCH="${2:?'--arch requires an architecture name'}"
            shift 2
            ;;
        -x|--cross)
            CROSS_COMPILE="${2:?'--cross requires a compiler prefix'}"
            shift 2
            ;;
        -c|--clean)
            DO_CLEAN=true
            shift
            ;;
        -i|--install)
            DO_INSTALL=true
            shift
            ;;
        -v|--verbose)
            VERBOSE=true
            shift
            ;;
        -h|--help)
            usage
            ;;
        -*)
            die "Unknown option: $1 (use --help for usage)"
            ;;
        *)
            if [[ -z "$MODULE_DIR" ]]; then
                MODULE_DIR="$1"
            else
                die "Unexpected argument: $1"
            fi
            shift
            ;;
    esac
done

# Default MODULE_DIR to current directory
MODULE_DIR="${MODULE_DIR:-.}"

# ---------------------------------------------------------------------------
# Validation
# ---------------------------------------------------------------------------
MODULE_DIR="$(cd "$MODULE_DIR" && pwd)" || die "Cannot access directory: $MODULE_DIR"

if [[ ! -f "$MODULE_DIR/Makefile" ]]; then
    die "No Makefile found in: $MODULE_DIR"
fi

# Determine the kernel build directory
if [[ -z "$KDIR" ]]; then
    RUNNING_KERNEL="$(uname -r)"
    KDIR="/lib/modules/${RUNNING_KERNEL}/build"
    info "No --kdir specified; using kernel headers for running kernel: $RUNNING_KERNEL"
fi

if [[ ! -d "$KDIR" ]]; then
    die "Kernel build directory not found: $KDIR
Install kernel headers with:
  apt install linux-headers-$(uname -r)   # Debian/Ubuntu
  dnf install kernel-devel-$(uname -r)    # Fedora/RHEL
Or specify a kernel source tree with: --kdir /path/to/linux"
fi

# Check for the kernel Makefile (sanity check that KDIR is a real kernel tree)
if [[ ! -f "$KDIR/Makefile" && ! -f "$KDIR/../Makefile" ]]; then
    info "WARNING: $KDIR does not look like a kernel build tree (no Makefile found)."
    info "         Build may fail. Continuing anyway."
fi

# ---------------------------------------------------------------------------
# Build options
# ---------------------------------------------------------------------------
MAKE_OPTS=(-j "$JOBS")

if [[ -n "$ARCH" ]]; then
    MAKE_OPTS+=(ARCH="$ARCH")
fi

if [[ -n "$CROSS_COMPILE" ]]; then
    # Verify the cross-compiler is on PATH
    CC="${CROSS_COMPILE}gcc"
    if ! command -v "$CC" &>/dev/null; then
        die "Cross-compiler not found: $CC
Install it with:
  apt install gcc-$(echo "$CROSS_COMPILE" | sed 's/-$//')"
    fi
    MAKE_OPTS+=(CROSS_COMPILE="$CROSS_COMPILE")
fi

if [[ "$VERBOSE" == "true" ]]; then
    MAKE_OPTS+=(V=1)
fi

# ---------------------------------------------------------------------------
# Build
# ---------------------------------------------------------------------------
info "Module source: $MODULE_DIR"
info "Kernel tree:   $KDIR"
[[ -n "$ARCH" ]] && info "Architecture:  $ARCH"
[[ -n "$CROSS_COMPILE" ]] && info "Cross-compile: $CROSS_COMPILE"
info "Parallel jobs: $JOBS"
info ""

# Clean if requested
if [[ "$DO_CLEAN" == "true" ]]; then
    info "Cleaning module directory..."
    make "${MAKE_OPTS[@]}" -C "$KDIR" M="$MODULE_DIR" clean
    info "Clean complete."
    info ""
fi

# Build
info "Building module..."
BUILD_START="$(date +%s)"

if ! make "${MAKE_OPTS[@]}" -C "$KDIR" M="$MODULE_DIR" modules; then
    echo ""
    die "Build failed. Check the error messages above."
fi

BUILD_END="$(date +%s)"
BUILD_SECS=$(( BUILD_END - BUILD_START ))
info "Build succeeded in ${BUILD_SECS}s."
info ""

# List the built .ko files
info "Built module(s):"
while IFS= read -r -d '' ko; do
    SIZE=$(stat -c '%s' "$ko" 2>/dev/null || stat -f '%z' "$ko" 2>/dev/null || echo "?")
    info "  $ko  (${SIZE} bytes)"
done < <(find "$MODULE_DIR" -maxdepth 2 -name "*.ko" -print0 2>/dev/null)

# Install if requested (requires root)
if [[ "$DO_INSTALL" == "true" ]]; then
    info ""
    info "Installing module(s) (requires root)..."
    if [[ $EUID -ne 0 ]]; then
        sudo make "${MAKE_OPTS[@]}" -C "$KDIR" M="$MODULE_DIR" modules_install
        sudo depmod -a
    else
        make "${MAKE_OPTS[@]}" -C "$KDIR" M="$MODULE_DIR" modules_install
        depmod -a
    fi
    info "Installation complete. Run 'modprobe <module_name>' to load."
fi
