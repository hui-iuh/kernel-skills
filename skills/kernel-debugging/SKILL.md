# Kernel Debugging

## When This Skill Applies

This skill applies whenever you need to diagnose problems in the Linux kernel itself or in kernel-mode code such as drivers, file systems, and subsystems. Specific scenarios include:

- **Kernel oops or panic**: The kernel printed a stack trace and either continued (oops) or halted (panic). You need to identify the faulting instruction and call chain.
- **System hang or deadlock**: The machine is unresponsive or a task is stuck. You need to determine what code is running and whether locks are involved.
- **Performance regression**: A workload became slower. You need to identify which kernel functions are consuming CPU time or causing excessive cache misses.
- **Tracing function calls**: You want to know which kernel functions are called during a particular operation, in what order, and how long each takes.
- **Memory corruption**: Use-after-free, buffer overflow, or uninitialized memory access. You need the exact allocation and free sites.
- **Memory leak**: Kernel memory is growing without being freed. You need the allocation call site.
- **Driver or subsystem debug messages**: A driver uses `pr_debug()` or `dev_dbg()` and you want to enable those messages at runtime without recompiling.

---

## Decision Tree: Which Tool for Which Problem

### Kernel oops or panic
1. Capture the full oops from `dmesg -T` or the serial console.
2. Identify the faulting address in the `RIP:` line and the call trace below it.
3. Use `scripts/decode_stacktrace.sh` with the unstripped `vmlinux` to resolve symbols and offsets to source lines.
4. For a full crash dump (panic + kdump configured), use the `crash` utility: `crash vmlinux /proc/vmcore`.
5. If CONFIG_DEBUG_INFO=y, use `addr2line -e vmlinux <address>` for individual addresses.

See: [crash-analysis.md](references/crash-analysis.md)

### Hang or deadlock
1. Use SysRq to get an immediate snapshot without rebooting:
   - `echo t > /proc/sysrq-trigger` — dump state of all threads to dmesg
   - `echo l > /proc/sysrq-trigger` — dump backtrace of all CPUs
2. Check dmesg for lockdep output (CONFIG_PROVE_LOCKING=y): look for "possible circular locking dependency".
3. If the system is still responding, use `ftrace` with the `function_graph` tracer to watch what a stuck task is executing.
4. Check for RCU stall messages: "INFO: rcu_sched self-detected stall on CPU".

See: [ftrace-guide.md](references/ftrace-guide.md), [crash-analysis.md](references/crash-analysis.md)

### Performance regression
1. Start with `perf stat -a sleep 5` for a system-wide counter snapshot (IPC, cache miss rate, branch misprediction rate).
2. Use `perf record -F 99 -ag sleep 10` followed by `perf report` to find the hot functions across all CPUs.
3. Generate a flamegraph for a visual overview of the call tree and where time is spent.
4. If the regression is in a specific subsystem, use `ftrace` with `function_graph` and `set_graph_function` to measure per-function latency.

See: [perf-guide.md](references/perf-guide.md)

### "What function is being called?"
Use the `ftrace` function tracer:
```
echo function > /sys/kernel/tracing/current_tracer
echo "vfs_*" > /sys/kernel/tracing/set_ftrace_filter
echo 1 > /sys/kernel/tracing/tracing_on
# ... trigger the operation ...
echo 0 > /sys/kernel/tracing/tracing_on
cat /sys/kernel/tracing/trace
```
Or use `trace-cmd record -p function -l 'vfs_*' sleep 1` for a more convenient wrapper.

See: [ftrace-guide.md](references/ftrace-guide.md)

### "Why is this slow?"
1. `perf record -F 99 -g -p <pid> sleep 30` then generate a flamegraph — identifies where CPU time is being spent in the call tree.
2. `bpftrace -e 'kretprobe:vfs_read { @us = hist(nsecs/1000); }'` — histogram of latency for a specific function.
3. `ftrace` with `function_graph` tracer and `set_graph_function` — shows nested call durations inline.

### Memory leak
Enable `CONFIG_DEBUG_KMEMLEAK=y`, then:
```
echo scan > /sys/kernel/debug/kmemleak
cat /sys/kernel/debug/kmemleak
```
Each reported leak includes the allocation call stack. See: [crash-analysis.md](references/crash-analysis.md)

### Use-after-free or buffer overflow
Enable `CONFIG_KASAN=y` (Kernel Address SANitizer). KASAN instruments every memory access and detects:
- Use-after-free: accessing memory after `kfree()`
- Out-of-bounds: reading or writing past the end of a slab allocation
- Use-before-init: reading uninitialized stack memory (with CONFIG_KASAN_STACK=y)

When a violation occurs, KASAN prints a detailed report including the access site, the original allocation site, and the free site. See: [crash-analysis.md](references/crash-analysis.md)

---

## ftrace Quickstart

ftrace is the in-kernel tracing framework. Its control interface is the `tracefs` filesystem, mounted at `/sys/kernel/tracing` (older kernels: `/sys/kernel/debug/tracing`).

```bash
# List available tracers
cat /sys/kernel/tracing/available_tracers

# Enable function tracing, filtered to a single function
echo function > /sys/kernel/tracing/current_tracer
echo vfs_read > /sys/kernel/tracing/set_ftrace_filter
echo 1 > /sys/kernel/tracing/tracing_on
cat /sys/kernel/tracing/trace_pipe   # streaming output
echo 0 > /sys/kernel/tracing/tracing_on
echo nop > /sys/kernel/tracing/current_tracer  # reset

# Function graph tracer: shows nested call tree with timing
echo function_graph > /sys/kernel/tracing/current_tracer
echo vfs_read > /sys/kernel/tracing/set_graph_function
echo 1 > /sys/kernel/tracing/tracing_on
```

The `trace-cmd` tool is a convenient wrapper around the raw tracefs interface:
```bash
trace-cmd record -p function_graph -g vfs_read sleep 1
trace-cmd report | head -100
```

See: [ftrace-guide.md](references/ftrace-guide.md)

---

## Dynamic Debug

Dynamic debug (dyndbg) provides runtime control over `pr_debug()` and `dev_dbg()` calls without recompiling. Requires `CONFIG_DYNAMIC_DEBUG=y`.

Control file: `/sys/kernel/debug/dynamic_debug/control`

```bash
# Enable all debug messages in a module
echo 'module usb +p' > /sys/kernel/debug/dynamic_debug/control

# Enable debug messages in a specific file
echo 'file drivers/usb/core/hub.c +p' > /sys/kernel/debug/dynamic_debug/control

# Enable with function name and line number in output
echo 'module my_driver +ptfl' > /sys/kernel/debug/dynamic_debug/control

# Enable at boot via kernel command line
dyndbg="file usb.c +p; module usb +p"

# Enable when loading a module
modprobe my_module dyndbg=+p
```

See: [dynamic-debug.md](references/dynamic-debug.md)

---

## dmesg

```bash
# Show kernel log with human-readable timestamps
dmesg -T

# Follow the log in real time (like tail -f)
dmesg -w

# Show only errors and above
dmesg -l err,crit,alert,emerg

# Show since last boot (useful on systems with persistent logs)
dmesg -T | grep -i "error\|oops\|bug\|warn"
```

The kernel ring buffer is fixed-size (typically 512 KB to several MB, controlled by `CONFIG_LOG_BUF_SHIFT`). On busy systems, old messages are overwritten. To avoid losing an oops, increase the buffer size via `log_buf_len=16M` on the kernel command line, or use a serial console which captures output unconditionally.

**Printk rate limiting**: The kernel rate-limits repeated identical messages using `printk_ratelimit()`. If you see "X callbacks suppressed" or a message appears only once when you expect it repeatedly, the call site uses rate limiting. Use `dyndbg` or a tracepoint to observe the actual call rate.

---

## Oops Decoding

A kernel oops has this structure:

```
BUG: unable to handle page fault for address: 0000000000000008
#PF: supervisor read access in kernel mode
#PF: error_code(0x0000) - not-present page
RIP: 0010:some_function+0x24/0x80
RSP: 0018:ffffc90000a6bdb8 EFLAGS: 00010246
...
Call Trace:
 <TASK>
 caller_function+0x4f/0xa0
 higher_caller+0x23/0x60
 ...
```

Key fields:
- `RIP`: instruction pointer at the time of the fault — this is where the crash happened. The `+0x24/0x80` means offset 0x24 into a function of size 0x80 bytes.
- `RSP`: stack pointer.
- `Call Trace`: the call chain leading to the crash. Read top-to-bottom = most recent to oldest frame.

**Resolving addresses to source lines:**

```bash
# Single address
addr2line -e vmlinux -i 0xffffffff8120ef35

# Full oops decoding (preferred — handles modules, inlined functions)
dmesg | ./scripts/decode_stacktrace.sh ./vmlinux [modules_dir]

# With objdump to see surrounding instructions
objdump -d --start-address=0xffffffff8120ef00 --stop-address=0xffffffff8120ef60 vmlinux
```

Requires `CONFIG_DEBUG_INFO=y`. For distribution kernels, install the `linux-image-<version>-dbg` or `kernel-debuginfo` package to get `vmlinux`.

---

## SysRq Magic Keys

SysRq provides emergency diagnostics when the system is partially hung. Enable it first:
```bash
echo 1 > /proc/sys/kernel/sysrq
```

Then trigger actions:
```bash
echo t > /proc/sysrq-trigger   # Show state of all threads (appears in dmesg)
echo m > /proc/sysrq-trigger   # Show memory info (free pages, slab, etc.)
echo l > /proc/sysrq-trigger   # Show backtrace of all CPUs
echo w > /proc/sysrq-trigger   # Show tasks in uninterruptible sleep (D state)
echo q > /proc/sysrq-trigger   # Show all armed hrtimers and clockevent devices
echo b > /proc/sysrq-trigger   # Reboot immediately (no sync)
echo s > /proc/sysrq-trigger   # Sync all filesystems
echo u > /proc/sysrq-trigger   # Remount all filesystems read-only
```

On a physical machine with a keyboard, hold `Alt+SysRq` (PrintScreen key) and press the letter. On a serial console, send `Break` followed by the letter. The mnemonic for a safe reboot is **REISUB**: Unraw, tErminate, kIll, Sync, Unmount, reBoot.

For a hung system, `echo l > /proc/sysrq-trigger` (all-CPU backtraces) combined with `echo t` (all threads) gives you the information lockdep would show, even without CONFIG_PROVE_LOCKING.

---

## Reference Files

- [ftrace-guide.md](references/ftrace-guide.md) — Complete ftrace and trace-cmd reference
- [perf-guide.md](references/perf-guide.md) — perf stat, record, report, flamegraphs, perf probe
- [dynamic-debug.md](references/dynamic-debug.md) — dyndbg query syntax, flags, boot and module parameters
- [crash-analysis.md](references/crash-analysis.md) — Oops anatomy, KASAN, kmemleak, lockdep, crash utility
