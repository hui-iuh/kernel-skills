#!/usr/bin/env bash
# load-module.sh — Load a kernel module (.ko) and watch dmesg output in real time.
#
# Usage:
#   ./load-module.sh [OPTIONS] MODULE.ko
#
# Arguments:
#   MODULE.ko    Path to the compiled kernel module file.
#
# Options:
#   -t, --timeout N      Seconds to watch dmesg after loading (default: 5).
#                        Set to 0 to skip dmesg watching.
#   -p, --params PARAMS  Module parameters to pass to insmod (e.g. "debug=1 count=10").
#   -u, --unload         Unload the module after --timeout seconds (useful for testing
#                        the full load/unload cycle).
#   -f, --filter REGEX   Filter dmesg output to lines matching REGEX.
#                        Defaults to the module name to reduce noise.
#   -F, --no-filter      Show all dmesg output (no filtering by module name).
#   -q, --quiet          Suppress informational messages from this script.
#   -h, --help           Show this help message.
#
# Examples:
#   # Load a module and watch dmesg for 5 seconds
#   ./load-module.sh my_module.ko
#
#   # Load with parameters and a longer watch window
#   ./load-module.sh --params "debug=1 interval_ms=500" --timeout 10 my_module.ko
#
#   # Load and unload (test the full lifecycle)
#   ./load-module.sh --unload --timeout 3 my_module.ko
#
#   # Load and watch all dmesg output (not just module messages)
#   ./load-module.sh --no-filter --timeout 8 my_module.ko
#
# Notes:
#   - Loading a kernel module requires root privileges (CAP_SYS_MODULE).
#     This script will use 'sudo' automatically if not running as root.
#   - Module output appears in dmesg via pr_info(), pr_err(), etc.
#     The output is also readable at /dev/kmsg and /proc/kmsg.
#   - If the module was built with CONFIG_DYNAMIC_DEBUG, debug messages
#     (pr_debug) are suppressed by default. Enable them with:
#       echo 'module <name> +p' > /sys/kernel/debug/dynamic_debug/control

set -euo pipefail

# ---------------------------------------------------------------------------
# Defaults
# ---------------------------------------------------------------------------
MODULE_PATH=""
TIMEOUT_SECS=5
MODULE_PARAMS=""
DO_UNLOAD=false
FILTER_REGEX=""           # empty = auto-detect from module name
NO_FILTER=false
QUIET=false

# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------
die() {
    echo "ERROR: $*" >&2
    exit 1
}

info() {
    [[ "$QUIET" == "true" ]] && return 0
    echo "[load-module] $*"
}

usage() {
    sed -n '2,/^# Notes/p' "$0" | sed 's/^# \?//'
    exit 0
}

# Run a command as root, using sudo if needed
run_as_root() {
    if [[ $EUID -eq 0 ]]; then
        "$@"
    else
        sudo "$@"
    fi
}

# ---------------------------------------------------------------------------
# Argument parsing
# ---------------------------------------------------------------------------
while [[ $# -gt 0 ]]; do
    case "$1" in
        -t|--timeout)
            TIMEOUT_SECS="${2:?'--timeout requires a number of seconds'}"
            shift 2
            ;;
        -p|--params)
            MODULE_PARAMS="${2:?'--params requires a parameter string'}"
            shift 2
            ;;
        -u|--unload)
            DO_UNLOAD=true
            shift
            ;;
        -f|--filter)
            FILTER_REGEX="${2:?'--filter requires a regex pattern'}"
            shift 2
            ;;
        -F|--no-filter)
            NO_FILTER=true
            shift
            ;;
        -q|--quiet)
            QUIET=true
            shift
            ;;
        -h|--help)
            usage
            ;;
        -*)
            die "Unknown option: $1 (use --help for usage)"
            ;;
        *)
            if [[ -z "$MODULE_PATH" ]]; then
                MODULE_PATH="$1"
            else
                die "Unexpected argument: $1"
            fi
            shift
            ;;
    esac
done

# ---------------------------------------------------------------------------
# Validation
# ---------------------------------------------------------------------------
if [[ -z "$MODULE_PATH" ]]; then
    echo "Usage: $0 [OPTIONS] MODULE.ko" >&2
    echo "Run '$0 --help' for full usage." >&2
    exit 1
fi

if [[ ! -f "$MODULE_PATH" ]]; then
    die "Module file not found: $MODULE_PATH"
fi

case "$MODULE_PATH" in
    *.ko) ;;
    *) info "WARNING: '$MODULE_PATH' does not have a .ko extension. Proceeding anyway." ;;
esac

if ! command -v insmod &>/dev/null; then
    die "insmod not found. Install kmod: apt install kmod"
fi

# ---------------------------------------------------------------------------
# Derive module name from the .ko filename (strip path and .ko extension)
# This is used for filtering dmesg output and for rmmod.
# ---------------------------------------------------------------------------
MODULE_BASENAME="$(basename "$MODULE_PATH" .ko)"

# Module names use underscores; the kernel treats hyphens and underscores
# as equivalent in most places, but for rmmod use the canonical name.
MODULE_NAME="${MODULE_BASENAME//-/_}"

# Set up dmesg filter
if [[ "$NO_FILTER" == "true" ]]; then
    DMESG_GREP=""
else
    DMESG_FILTER="${FILTER_REGEX:-$MODULE_NAME}"
    DMESG_GREP="$DMESG_FILTER"
fi

# ---------------------------------------------------------------------------
# Check if the module is already loaded
# ---------------------------------------------------------------------------
if lsmod | awk '{print $1}' | grep -qx "$MODULE_NAME"; then
    info "WARNING: Module '$MODULE_NAME' is already loaded."
    info "         Unload it first with: sudo rmmod $MODULE_NAME"
    die "Module already loaded"
fi

# ---------------------------------------------------------------------------
# Start dmesg watcher in background (before insmod, to capture all output)
# ---------------------------------------------------------------------------
DMESG_PID=""
DMESG_LOG=""

if [[ "$TIMEOUT_SECS" -gt 0 ]]; then
    # Use a temporary file to capture dmesg output for display after insmod
    DMESG_LOG="$(mktemp /tmp/load-module-dmesg.XXXXXX)"

    info "Watching dmesg for ${TIMEOUT_SECS}s (filter: '${DMESG_GREP:-<all messages>}')..."
    info ""

    if [[ -n "$DMESG_GREP" ]]; then
        # dmesg -w: follow mode (like tail -f). Filter to module-related lines.
        # We write to the log file AND to stdout via tee.
        dmesg -w --color=always 2>/dev/null \
            | grep --line-buffered -E "$DMESG_GREP" \
            | tee "$DMESG_LOG" &
    else
        dmesg -w --color=always 2>/dev/null | tee "$DMESG_LOG" &
    fi
    DMESG_PID=$!
fi

# ---------------------------------------------------------------------------
# Load the module
# ---------------------------------------------------------------------------
info "Loading: insmod $MODULE_PATH $MODULE_PARAMS"

INSMOD_EXIT=0
if [[ -n "$MODULE_PARAMS" ]]; then
    # shellcheck disable=SC2086
    run_as_root insmod "$MODULE_PATH" $MODULE_PARAMS || INSMOD_EXIT=$?
else
    run_as_root insmod "$MODULE_PATH" || INSMOD_EXIT=$?
fi

if [[ "$INSMOD_EXIT" -ne 0 ]]; then
    # Kill dmesg watcher before dying so we see its output
    if [[ -n "$DMESG_PID" ]]; then
        sleep 1
        kill "$DMESG_PID" 2>/dev/null || true
        wait "$DMESG_PID" 2>/dev/null || true
    fi
    [[ -n "$DMESG_LOG" ]] && rm -f "$DMESG_LOG"
    echo ""
    die "insmod failed (exit code $INSMOD_EXIT). See dmesg output above and 'dmesg | tail -20'."
fi

info "insmod succeeded."

# ---------------------------------------------------------------------------
# Wait for dmesg output, then stop the watcher
# ---------------------------------------------------------------------------
if [[ -n "$DMESG_PID" ]]; then
    # Let the watcher run for the requested timeout
    sleep "$TIMEOUT_SECS"

    # Stop the background dmesg process
    kill "$DMESG_PID" 2>/dev/null || true
    wait "$DMESG_PID" 2>/dev/null || true

    echo ""
    info "dmesg watch complete (${TIMEOUT_SECS}s)."
    [[ -n "$DMESG_LOG" ]] && rm -f "$DMESG_LOG"
fi

# ---------------------------------------------------------------------------
# Show module status
# ---------------------------------------------------------------------------
echo ""
info "Module status:"
if lsmod | awk '{print $1}' | grep -qx "$MODULE_NAME"; then
    lsmod | awk 'NR==1 || $1=="'"$MODULE_NAME"'"'
    info "Module is loaded."
else
    info "WARNING: Module '$MODULE_NAME' is not in lsmod (it may have already unloaded itself)."
fi

# Show any sysfs parameters exposed by the module
PARAMS_DIR="/sys/module/${MODULE_NAME}/parameters"
if [[ -d "$PARAMS_DIR" ]]; then
    PARAM_FILES=("$PARAMS_DIR"/*)
    if [[ ${#PARAM_FILES[@]} -gt 0 && -f "${PARAM_FILES[0]}" ]]; then
        echo ""
        info "Module parameters (/sys/module/${MODULE_NAME}/parameters/):"
        for param_file in "$PARAMS_DIR"/*; do
            param_name="$(basename "$param_file")"
            param_value="$(cat "$param_file" 2>/dev/null || echo '<unreadable>')"
            info "  $param_name = $param_value"
        done
    fi
fi

# ---------------------------------------------------------------------------
# Unload (optional)
# ---------------------------------------------------------------------------
if [[ "$DO_UNLOAD" == "true" ]]; then
    echo ""
    info "Unloading module: rmmod $MODULE_NAME"

    # Start dmesg watcher again for the unload messages
    if [[ "$TIMEOUT_SECS" -gt 0 ]]; then
        if [[ -n "$DMESG_GREP" ]]; then
            dmesg -w --color=always 2>/dev/null | grep --line-buffered -E "$DMESG_GREP" &
        else
            dmesg -w --color=always 2>/dev/null &
        fi
        DMESG_PID=$!
    fi

    RMMOD_EXIT=0
    run_as_root rmmod "$MODULE_NAME" || RMMOD_EXIT=$?

    if [[ -n "$DMESG_PID" ]]; then
        sleep 2
        kill "$DMESG_PID" 2>/dev/null || true
        wait "$DMESG_PID" 2>/dev/null || true
    fi

    if [[ "$RMMOD_EXIT" -ne 0 ]]; then
        die "rmmod failed (exit code $RMMOD_EXIT)."
    fi

    echo ""
    info "Module '$MODULE_NAME' unloaded successfully."
fi

echo ""
info "Tip: run 'dmesg | tail -30' to see the full kernel log."
info "Tip: run 'dmesg -w' to follow the kernel log in real time."
