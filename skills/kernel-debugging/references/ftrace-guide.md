# ftrace Guide

## What Is ftrace

ftrace is the Linux kernel's built-in tracing framework. Unlike external tools that attach from userspace, ftrace instruments code inside the kernel itself using compiler-inserted trampoline call sites (`mcount` / `__fentry__` with `CONFIG_DYNAMIC_FTRACE=y`). This means it can trace every single function call in the kernel with very low overhead when enabled, and near-zero overhead when disabled.

The control interface is the `tracefs` pseudo-filesystem, typically mounted at:
- `/sys/kernel/tracing` (modern kernels, 5.x+, mounted by systemd)
- `/sys/kernel/debug/tracing` (older, or when only debugfs is mounted)

Verify the mount point:
```bash
mount | grep -E 'tracefs|debugfs'
```

All ftrace operations are performed by reading and writing files in this directory. No special binaries are required for basic use, though `trace-cmd` provides a convenient wrapper.

---

## Available Tracers

```bash
cat /sys/kernel/tracing/available_tracers
```

Common tracers and what they do:

| Tracer | Description |
|---|---|
| `nop` | Default, no tracing. Use this to "reset" the tracer. |
| `function` | Records every kernel function call with timestamp and CPU. |
| `function_graph` | Records function entry and exit, shows nested call tree with per-call duration. |
| `irqsoff` | Tracks the single longest period where interrupts were disabled. Reports the offending call chain. |
| `preemptoff` | Tracks the longest period where kernel preemption was disabled. |
| `preemptirqsoff` | Combination: tracks longest period where either preemption or interrupts were off. |
| `sched_switch` | Records every context switch and wakeup event. Useful for latency and scheduling analysis. |
| `blk` | Block I/O tracer (used by blktrace). |
| `hwlat` | Hardware latency detector — measures SMI/NMI latency from external hardware. |

---

## Basic Function Tracing

```bash
# Step 1: Select the function tracer
echo function > /sys/kernel/tracing/current_tracer

# Step 2: (Optional) Filter to specific functions — without a filter, ALL kernel
# functions are traced which generates enormous output
echo vfs_read > /sys/kernel/tracing/set_ftrace_filter

# Step 3: Enable tracing
echo 1 > /sys/kernel/tracing/tracing_on

# Step 4: Trigger the workload you want to trace
ls /tmp

# Step 5: Disable tracing
echo 0 > /sys/kernel/tracing/tracing_on

# Step 6: Read the trace buffer
cat /sys/kernel/tracing/trace

# Step 7: Reset (important — always clean up)
echo nop > /sys/kernel/tracing/current_tracer
echo > /sys/kernel/tracing/set_ftrace_filter
echo > /sys/kernel/tracing/trace   # clear the buffer
```

**Streaming output** (reads the trace as it is written, like `tail -f`):
```bash
cat /sys/kernel/tracing/trace_pipe
```
`trace_pipe` is consumed as it is read, unlike `trace` which is a snapshot. Use `trace_pipe` when you want live output; use `trace` when you want to examine a fixed window after the fact.

**Trace output format:**
```
# tracer: function
#
# TASK-PID   CPU#  IRQS-off  NEED-RESCHED  HARDIRQ/SOFTIRQ  PREEMPT-DEPTH  TIMESTAMP  FUNCTION
#              |      |            |             |               |                |         |
          ls-1234  [001]    .   .    .   .      0.123456: vfs_read <-ksys_read
```

---

## Function Graph Tracer

`function_graph` traces both function entry and exit, giving you a nested call tree with the duration of each call:

```bash
echo function_graph > /sys/kernel/tracing/current_tracer

# Focus on a specific function and everything it calls
echo vfs_read > /sys/kernel/tracing/set_graph_function

echo 1 > /sys/kernel/tracing/tracing_on
cat /tmp/testfile
echo 0 > /sys/kernel/tracing/tracing_on
cat /sys/kernel/tracing/trace
```

Sample output:
```
# CPU  DURATION         FUNCTION CALLS
# |    |   |             |   |   |   |
 1)               |  vfs_read() {
 1)               |    rw_verify_area() {
 1)   0.342 us    |      security_file_permission();
 1)   1.456 us    |    }
 1)               |    ext4_file_read_iter() {
 1)               |      generic_file_read_iter() {
 1) + 12.345 us   |        filemap_read();
 1)  15.234 us    |      }
 1)  16.890 us    |    }
 1)  19.234 us    |  }
```

Duration markers: `+` means >10us, `!` means >100us, `#` means >1ms. Functions without a duration marker completed in under 10us.

**Trace options for function_graph:**
```bash
# Show CPU number in output (enabled by default)
echo 1 > /sys/kernel/tracing/options/funcgraph-cpu

# Show process name and PID
echo 1 > /sys/kernel/tracing/options/funcgraph-proc

# Show absolute timestamps
echo 1 > /sys/kernel/tracing/options/funcgraph-abstime

# Control nesting depth (default 0 = unlimited)
echo 5 > /sys/kernel/tracing/max_graph_depth
```

---

## Wildcards and Multiple Filters

`set_ftrace_filter` and `set_graph_function` accept shell-style wildcards:

```bash
# Trace all functions starting with vfs_
echo "vfs_*" > /sys/kernel/tracing/set_ftrace_filter

# Append additional patterns (note >>)
echo "ext4_*" >> /sys/kernel/tracing/set_ftrace_filter

# View current filter
cat /sys/kernel/tracing/set_ftrace_filter

# Clear filter (trace everything — be careful)
echo > /sys/kernel/tracing/set_ftrace_filter
```

**Notrace filter** — exclude functions from tracing even when they would otherwise match:
```bash
echo "ext4_validate_*" > /sys/kernel/tracing/set_ftrace_notrace
```

---

## Stack Tracing

To record the full call stack at each function entry (useful for understanding who is calling a function):

```bash
echo function > /sys/kernel/tracing/current_tracer
echo my_target_function > /sys/kernel/tracing/set_ftrace_filter
echo 1 > /sys/kernel/tracing/options/func_stack_trace
echo 1 > /sys/kernel/tracing/tracing_on
```

Output will include a full stack trace below each function entry line. This is expensive — use with a tight filter.

---

## Per-Task Filtering

To trace only a specific process:

```bash
# Trace only PID 1234
echo 1234 > /sys/kernel/tracing/set_ftrace_pid

# Remove PID filter
echo > /sys/kernel/tracing/set_ftrace_pid
```

Or with trace-cmd (see below): `trace-cmd record -p function -P <pid>`

---

## Tracepoints via ftrace

Tracepoints are static instrumentation points compiled into the kernel. Unlike the function tracer (which instruments every function), tracepoints are placed at semantically meaningful locations and expose structured data.

```bash
# List all tracepoint subsystems
ls /sys/kernel/tracing/events/

# List events in a subsystem
ls /sys/kernel/tracing/events/syscalls/

# Enable a specific tracepoint
echo 1 > /sys/kernel/tracing/events/syscalls/sys_enter_openat/enable

# View the event format (field names and types)
cat /sys/kernel/tracing/events/syscalls/sys_enter_openat/format

# Enable all events in a subsystem
echo 1 > /sys/kernel/tracing/events/syscalls/enable

# Add a filter (only trace openat for a specific PID)
echo "common_pid == 1234" > /sys/kernel/tracing/events/syscalls/sys_enter_openat/filter

# Enable tracing and read output
echo 1 > /sys/kernel/tracing/tracing_on
cat /sys/kernel/tracing/trace_pipe

# Disable all events
echo 0 > /sys/kernel/tracing/events/enable
```

Tracepoints have very low overhead (a single branch instruction when disabled) and are stable ABI, unlike kprobes which track raw kernel internals.

---

## kprobes via ftrace

kprobes attach dynamic probes to any kernel instruction address. Through the ftrace interface, you can add kprobes and read their output through the trace buffer.

```bash
# Add a kprobe on function entry, capturing arguments
# %di = first argument (file*), %si = second argument (buf*), %dx = third (count)
echo 'p:myprobe vfs_read file=%di buf=%si count=%dx' > /sys/kernel/tracing/kprobe_events

# Add a return probe to capture the return value
echo 'r:myretprobe vfs_read retval=$retval' >> /sys/kernel/tracing/kprobe_events

# Enable the probe
echo 1 > /sys/kernel/tracing/events/kprobes/myprobe/enable
echo 1 > /sys/kernel/tracing/events/kprobes/myretprobe/enable

echo 1 > /sys/kernel/tracing/tracing_on
cat /sys/kernel/tracing/trace_pipe

# Remove all kprobes
echo > /sys/kernel/tracing/kprobe_events
```

Register syntax: `p[:[group/]name] func[+offset] [fetchargs]`
Fetch argument syntax: `%reg`, `$retval`, `@address`, `+offset(ptr)` for dereference.

---

## trace-cmd: The ftrace Wrapper

`trace-cmd` provides a more ergonomic interface to ftrace, handles setup/teardown, and saves trace data to binary files for later analysis.

**Installation:**
```bash
apt install trace-cmd    # Debian/Ubuntu
dnf install trace-cmd    # Fedora/RHEL
```

**Basic recording:**
```bash
# Record function_graph trace for a command
trace-cmd record -p function_graph -g vfs_read sleep 1

# Record with event tracing
trace-cmd record -e sched:sched_switch -e sched:sched_wakeup sleep 1

# Record function trace for a specific PID at 1000 events/s
trace-cmd record -p function -P 1234 -l "vfs_*" sleep 5

# Record system-wide with call stacks
trace-cmd record -p function --func-stack -a sleep 1
```

**Analyzing recorded data:**
```bash
# Interactive report
trace-cmd report

# First 100 lines
trace-cmd report | head -100

# Report from a specific file
trace-cmd report trace.dat

# Show latency-formatted output
trace-cmd report -l
```

**Listing available events and functions:**
```bash
trace-cmd list -e          # list all tracepoint events
trace-cmd list -e "sched*" # filter by pattern
trace-cmd list -f "vfs_*"  # list traceable functions matching pattern
trace-cmd list -p          # list available plugins/tracers
```

**Splitting and filtering recorded data:**
```bash
# Extract only events from one CPU
trace-cmd split -c 0 trace.dat

# Show only events from a specific task
trace-cmd report | grep " myprocess-"
```

---

## irqsoff and preemptoff Tracers

These latency tracers find the longest period where interrupts or preemption were disabled, which causes scheduling latency. They record the trace leading up to the maximum latency detected.

```bash
# Find worst-case interrupt disable latency
echo irqsoff > /sys/kernel/tracing/current_tracer
echo 1 > /sys/kernel/tracing/tracing_on

# Run workload...

echo 0 > /sys/kernel/tracing/tracing_on
cat /sys/kernel/tracing/trace

# The output shows the maximum latency detected and the call chain
# that caused it, e.g.:
# irqsoff latency trace v1.1.5 on 6.1.0
# latency: 42 us, #4/4, CPU#1 | (M:preempt VP:0, KP:0, SP:0 HP:0 #P:8)
```

Reset between runs to clear the maximum:
```bash
echo 0 > /sys/kernel/tracing/tracing_max_latency
```

---

## Useful Options

```bash
# Show which options are available and their current state
cat /sys/kernel/tracing/trace_options

# Common options:
echo 1 > /sys/kernel/tracing/options/sym-offset     # show symbol+offset
echo 1 > /sys/kernel/tracing/options/sym-addr       # show symbol address
echo 1 > /sys/kernel/tracing/options/print-parent   # show calling function
echo 1 > /sys/kernel/tracing/options/stacktrace     # stack trace on each event
echo 1 > /sys/kernel/tracing/options/userstacktrace # userspace stack trace

# Set trace buffer size (KB per CPU)
echo 65536 > /sys/kernel/tracing/buffer_size_kb
```

---

## Trigger Commands

Triggers execute actions automatically when a tracepoint fires, without keeping the tracer running:

```bash
# Dump a stack trace whenever ext4_da_write_begin is called
echo 'stacktrace' > /sys/kernel/tracing/events/ext4/ext4_da_write_begin/trigger

# Enable another event when this one fires (cross-trigger)
echo 'enable_event:sched:sched_switch' > /sys/kernel/tracing/events/irq/irq_handler_entry/trigger

# Take a snapshot of the ring buffer when a latency exceeds a threshold
echo 'snapshot if nr_rqs > 100' > /sys/kernel/tracing/events/block/block_rq_insert/trigger

# Remove a trigger
echo '!stacktrace' > /sys/kernel/tracing/events/ext4/ext4_da_write_begin/trigger
```

---

## Histogram Triggers (histograms in-kernel)

```bash
# Count how many times each syscall was called, keyed by common_pid
echo 'hist:key=id.syscall,common_pid:sort=hitcount' \
    > /sys/kernel/tracing/events/raw_syscalls/sys_enter/trigger

# Read the histogram
cat /sys/kernel/tracing/events/raw_syscalls/sys_enter/hist

# Latency histogram: measure time between two tracepoints
echo 'hist:key=common_pid:ts0=common_timestamp' \
    > /sys/kernel/tracing/events/sched/sched_wakeup/trigger
echo 'hist:key=common_pid:lat=common_timestamp-$ts0:sort=lat' \
    > /sys/kernel/tracing/events/sched/sched_switch/trigger
cat /sys/kernel/tracing/events/sched/sched_switch/hist
```
