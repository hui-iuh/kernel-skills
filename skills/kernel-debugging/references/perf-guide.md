# perf Guide

## What Is perf

`perf` (also called `perf_events`) is the primary performance analysis tool for Linux. It provides access to hardware performance monitoring counters (PMCs), kernel software counters, and dynamic instrumentation via kprobes and uprobes — all through a single unified interface.

perf works by programming the CPU's PMU (Performance Monitoring Unit) to count events (cycles, instructions, cache misses, etc.) or to interrupt at a fixed sampling rate and capture the current instruction pointer and call stack. This gives both exact counts and statistical call-graph profiles with very low overhead.

---

## Installation

```bash
# Debian/Ubuntu
apt install linux-perf
# The binary may be named perf-<version> — create an alias or symlink
ls /usr/bin/perf*

# Fedora/RHEL/CentOS
dnf install perf

# From kernel source (always matches running kernel)
cd linux/tools/perf
make
sudo make install

# Verify perf can access kernel symbols
sudo perf list | head -20
```

**Paranoia level** — controls what unprivileged users can do:
```bash
cat /proc/sys/kernel/perf_event_paranoid
# -1: no restrictions (not recommended for production)
#  0: allow all CPU events, disallow raw tracepoint access
#  1: allow all CPU events (default on many distros)
#  2: disallow CPU events from unprivileged users
#  3: disallow all perf_event_open (some distros)

# Temporarily allow full access
echo -1 | sudo tee /proc/sys/kernel/perf_event_paranoid
```

---

## perf stat: Count Hardware and Software Events

`perf stat` runs a command (or attaches to a process) and prints a table of event counts when it exits.

**Basic usage:**
```bash
# Count default events for a command
perf stat ls

# Count specific events
perf stat -e cache-misses,cache-references,instructions,cycles ls

# Derive IPC (instructions per cycle) and cache hit rate automatically
perf stat -e instructions,cycles,cache-references,cache-misses ls

# System-wide for 1 second (all CPUs)
perf stat -a sleep 1

# Attach to an existing process by PID
perf stat -p <pid>

# Attach to a process for a fixed duration
perf stat -p <pid> sleep 5

# Count per-CPU (shows breakdown by CPU)
perf stat -a --per-cpu sleep 1

# Count per-thread for a multithreaded process
perf stat -p <pid> --per-thread sleep 1

# Repeat N times and show average/variance (useful for microbenchmarks)
perf stat -r 10 ./benchmark
```

**Selecting events:**
```bash
# List all available events
perf list

# List only hardware events
perf list hardware

# List software events
perf list software

# List tracepoint events
perf list tracepoint | head -50

# Use raw hardware event codes (CPU-specific)
perf stat -e r0412 ls   # example: LLC load misses on Intel
```

**Interpreting output:**
```
 Performance counter stats for 'ls':

        1,234,567      instructions              #    2.34  insn per cycle
          527,812      cycles
           12,345      cache-misses              #    1.23% of all cache refs
        1,003,456      cache-references

       0.003821432 seconds time elapsed
```

Low IPC (below 1.0) suggests memory-bound or pipeline-stall issues. High cache-miss rate suggests working set exceeds cache size or poor locality.

---

## perf record: Sample the Call Stack

`perf record` samples the running program at a fixed frequency (or on each occurrence of an event) and saves the samples to `perf.data` in the current directory.

**Basic sampling:**
```bash
# Sample with call graphs (uses frame pointer unwinding by default)
perf record -g ls

# More accurate call graphs using DWARF debug info (larger output)
perf record --call-graph dwarf ls

# Sample at 99 Hz (99 interrupts per second) for 10 seconds
perf record -F 99 -p <pid> sleep 10

# System-wide, all CPUs, with call graphs
perf record -a -g sleep 10

# Sample on a specific event instead of the timer
perf record -e cache-misses -g command

# Sample page faults with call stacks (useful for finding unnecessary faults)
perf record -e page-faults -g command

# Record with DWARF unwinding (most accurate, required if no frame pointers)
perf record -F 99 -p <pid> --call-graph dwarf sleep 30

# Record kernel functions only (exclude userspace samples)
perf record -F 99 -K -a sleep 5
```

**Output:** `perf.data` in the current directory. View with `perf report`.

**Controlling output:**
```bash
# Write to a specific file
perf record -o /tmp/my_trace.data -F 99 -ag sleep 10

# Limit the size of perf.data (overwrite ring buffer)
perf record -F 99 --size 100M -ag  # ring-buffer mode, keep last 100MB
```

---

## perf report: Analyze Recorded Data

```bash
# Interactive TUI (navigate with arrow keys, Enter to expand, q to quit)
perf report

# Non-interactive text output (scriptable)
perf report --stdio

# Sort by different fields
perf report --sort comm,dso,sym     # command, shared library, symbol
perf report --sort dso,sym          # library and symbol only

# Show only kernel symbols
perf report --dsos kernel.kallsyms --stdio

# Read from a specific file
perf report -i /tmp/my_trace.data --stdio

# Show call chains (caller/callee relationships)
perf report --call-graph graph --stdio | head -100

# Filter by command name
perf report --comm myprocess --stdio

# Show annotated assembly for a symbol
perf report --stdio --symbol-filter vfs_read
# or in TUI, navigate to the symbol and press 'a'
```

**In the TUI:**
- Arrow keys / Enter: navigate the call tree
- `a`: annotate (show source/assembly with hit counts)
- `s`: sort options
- `p`: show percentages
- `q` / `Esc`: quit or go back

---

## Flamegraphs with perf

Flamegraphs (invented by Brendan Gregg) visualize the sampled call stacks as a stacked bar chart where width represents time and stack frames are stacked vertically. They make it easy to spot the widest (hottest) code paths at a glance.

```bash
# Step 1: Record with call graphs (30 seconds at 99Hz, system-wide)
perf record -F 99 -a -g sleep 30

# Step 2: Get FlameGraph scripts
git clone https://github.com/brendangregg/FlameGraph
# (or install via package manager if available)

# Step 3: Generate the flamegraph
perf script | \
    ./FlameGraph/stackcollapse-perf.pl | \
    ./FlameGraph/flamegraph.pl > flame.svg

# Open in browser
xdg-open flame.svg   # Linux desktop
# or copy to a web server and open in browser

# Variations:
# Kernel-only flamegraph
perf script | ./FlameGraph/stackcollapse-perf.pl --kernel | \
    ./FlameGraph/flamegraph.pl --title "Kernel CPU Flame Graph" > kernel.svg

# Filter to a specific process
perf script | grep "^myprocess" | ./FlameGraph/stackcollapse-perf.pl | \
    ./FlameGraph/flamegraph.pl > myprocess.svg

# Off-CPU flamegraph (time spent blocked, not running)
# Requires perf record -e sched:sched_switch with call graphs
perf record -e sched:sched_switch -a -g sleep 10
perf script | ./FlameGraph/stackcollapse-perf.pl | \
    ./FlameGraph/flamegraph.pl > offcpu.svg
```

**Reading a flamegraph:**
- The x-axis is alphabetical within each level (not time).
- Width of each box is proportional to the fraction of samples where that function appeared in the stack.
- The y-axis is stack depth (bottom = on-CPU, top = where time was spent).
- Look for wide boxes near the top — those are your hotspots.

---

## perf trace: strace-Like Syscall Tracing

`perf trace` records system calls with timing, similar to `strace` but with much lower overhead (it uses the kernel's tracepoints rather than ptrace).

```bash
# Trace syscalls for a command
perf trace ls

# Attach to a running process
perf trace -p <pid>

# Show only specific syscalls
perf trace -e openat,read,write ls

# Show syscalls system-wide for 5 seconds
perf trace -a sleep 5

# Show summary (count and total time per syscall, like strace -c)
perf trace --summary ls

# Show calls slower than 1ms
perf trace --duration 1000 ls

# Combine with perf record for later analysis
perf trace record ls
```

Output format:
```
   0.000 ( 0.015 ms): openat(AT_FDCWD, "/etc/ld.so.cache", O_RDONLY|O_CLOEXEC) = 3
   0.018 ( 0.008 ms): fstat(3, {st_size=79543, ...})           = 0
```

---

## perf probe: Dynamic Instrumentation

`perf probe` creates dynamic probes at arbitrary kernel (or userspace) locations, similar to kprobes but managed through the perf interface.

```bash
# Add a probe on a kernel function, capturing arguments
perf probe --add 'vfs_read file size'
# 'file' and 'size' are argument names from the function signature

# Add a probe at a specific line in kernel source
perf probe --add 'vfs_read:10'    # line 10 of vfs_read

# Add a return probe (captures return value)
perf probe --add 'vfs_read%return retval=$retval'

# List available variables at a probe point (requires debug info)
perf probe -V vfs_read

# List currently defined probes
perf probe --list

# Record events from a probe
perf record -e probe:vfs_read -aR sleep 5

# View the recorded events
perf script

# Remove a probe
perf probe --del probe:vfs_read

# Userspace probe (on a binary or library)
perf probe -x /usr/lib/x86_64-linux-gnu/libc.so.6 --add malloc
perf record -e probe_libc:malloc -p <pid> sleep 5
perf script
```

Requires `CONFIG_KPROBES=y` and kernel debug info for variable/argument access.

---

## perf top: Live Top-Like View

`perf top` samples in real time and shows a continuously updated list of hot functions — similar to `top` but for CPU profiling.

```bash
# System-wide live view
perf top

# Kernel symbols only (no userspace noise)
perf top -K

# Attach to a specific process
perf top -p <pid>

# Sort by specific fields
perf top --sort comm,sym

# Higher sampling frequency (more overhead but more accurate)
perf top -F 4000

# Specific event (e.g., cache misses instead of cycles)
perf top -e cache-misses
```

In the TUI, press `a` on a symbol to see annotated source/assembly, and `h` for help.

---

## Hardware Events Reference

These events are available on most x86 CPUs (exact names may vary; use `perf list` to see what your CPU supports):

| Event | Description |
|---|---|
| `cycles` | CPU clock cycles |
| `instructions` | Instructions retired |
| `cache-references` | Last-level cache accesses |
| `cache-misses` | Last-level cache misses |
| `branch-instructions` | Branch instructions |
| `branch-misses` | Branch mispredictions |
| `page-faults` | Page faults (software event) |
| `context-switches` | Context switches (software event) |
| `cpu-migrations` | Process migrated to different CPU |
| `major-faults` | Major page faults (required disk I/O) |
| `minor-faults` | Minor page faults (no disk I/O needed) |
| `alignment-faults` | Unaligned memory accesses |

**Derived metrics** (compute from raw events):
- IPC = instructions / cycles (good code: 2-4 IPC; memory-bound: <1)
- Cache hit rate = 1 - (cache-misses / cache-references)
- Branch misprediction rate = branch-misses / branch-instructions

---

## Kernel Symbol Resolution

For perf to show kernel symbol names instead of raw addresses:

```bash
# Method 1: /proc/kallsyms (always available, no debug info needed)
# perf uses this automatically when run as root

# Method 2: Install kernel debug package
apt install linux-image-$(uname -r)-dbg   # Debian/Ubuntu
dnf debuginfo-install kernel              # Fedora/RHEL

# Method 3: Build kernel with CONFIG_DEBUG_INFO=y and point perf at vmlinux
perf report -k /path/to/vmlinux

# Verify symbol resolution is working
perf report --stdio | grep -v "0x" | head -20
# If you see raw hex addresses, symbol resolution is not working
```

---

## Common Recipes

**Find what's using CPU right now:**
```bash
perf top -K
```

**Profile a command and get a quick text report:**
```bash
perf record -g ./mycommand && perf report --stdio | head -50
```

**Find the source of page faults in a process:**
```bash
perf record -e page-faults --call-graph dwarf -p <pid> sleep 10
perf report --stdio | head -50
```

**Count cache misses system-wide for 10 seconds:**
```bash
perf stat -a -e cache-misses,cache-references,cycles,instructions sleep 10
```

**Profile kernel functions called during a disk write:**
```bash
perf record -e block:block_rq_issue -ag -F 99 dd if=/dev/zero of=/tmp/test bs=1M count=100
perf report --stdio | head -30
```

**Find hottest kernel functions across entire system:**
```bash
perf record -F 99 -K -a -g sleep 10
perf report -K --stdio | head -40
```
