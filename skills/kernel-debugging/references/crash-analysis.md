# Kernel Crash and Oops Analysis

## Overview

When the kernel detects an unrecoverable error it emits a structured diagnostic message to the kernel log and either continues execution (oops) or halts the system (panic). Understanding how to read and decode these messages is the most fundamental kernel debugging skill.

Oops vs panic:
- **Oops**: The kernel detected an error but decided it was recoverable. The faulting task is killed, a stack trace is printed, and the system continues. Repeated oopses or oopses in critical paths can destabilize the system.
- **Panic**: The kernel considers the error unrecoverable (`panic_on_oops=1`, explicit `panic()` call, double fault, etc.) and halts or reboots. With kdump configured, a crash dump is captured before halt.

---

## Reading a Kernel Oops

A typical oops looks like this:

```
BUG: unable to handle page fault for address: 0000000000000018
#PF: supervisor read access in kernel mode
#PF: error_code(0x0000) - not-present page
PGD 0 P4D 0
Oops: 0000 [#1] PREEMPT SMP PTI
CPU: 3 PID: 1234 Comm: myprocess Tainted: G           OE     5.15.0 #1
Hardware name: QEMU Standard PC (i440FX + PIIX, 1996), BIOS 1.16.0
RIP: 0010:my_driver_read+0x24/0x80 [my_driver]
Code: 48 8b 07 48 85 c0 74 1a 48 8b 40 18 48 85 c0 74 10 ...
RSP: 0018:ffffc90000a6bdb8 EFLAGS: 00010246
RAX: 0000000000000000 RBX: ffff8881003e4000 RCX: 0000000000000000
RDX: 0000000000000001 RSI: 00007f9abc123456 RDI: ffff8881003e4000
...
FS:  00007f9abc123700(0000) GS:ffff88813fd80000(0000) knlGS:0000000000000000
CS:  0010 DS: 0000 ES: 0000 CR0: 0000000080050033
CR2: 0000000000000018 CR3: 000000000b12e001 CR4: 00000000003706e0
Call Trace:
 <TASK>
 vfs_read+0xb7/0x1a0
 ksys_read+0x5f/0xe0
 do_syscall_64+0x43/0x90
 entry_SYSCALL_64_after_hwframe+0x44/0xae
RIP: 0033:0x7f9a...
...
CR2: 0000000000000018
---[ end trace 8e3b4f2a3c1d5e6f ]---
```

**Anatomy of each section:**

**First line — what happened:**
- `BUG: unable to handle page fault for address: 0x18` — a null pointer dereference (offset 0x18 into a NULL struct pointer). Common: `0x0` = exact NULL deref; small offsets = NULL struct pointer with field access; large kernel addresses = use-after-free or bad pointer.
- Other first-line forms: `general protection fault`, `divide error`, `BUG: scheduling while atomic`, `WARNING: CPU: X PID: Y`, `KASAN: use-after-free`.

**`Oops: 0000 [#1]`:**
- The hex is the page fault error code. Bit 0: 0=not-present, 1=protection violation. Bit 1: 0=read, 1=write. Bit 2: 0=kernel mode, 1=user mode. Bit 4: 1=instruction fetch.
- `[#1]` = this is the first oops (subsequent oopses on a destabilized system are `[#2]`, etc.).

**`Tainted: G OE`:**
Flags indicating kernel state. `G`=all modules GPL, `O`=out-of-tree module loaded, `E`=unsigned module. A tainted kernel may be rejected for upstream bug reports.

**`RIP: 0010:my_driver_read+0x24/0x80 [my_driver]`:**
The instruction pointer at the time of the fault. Format: `segment:symbol+offset/function_size [module]`. This is the exact location of the crash. `0x24` bytes into `my_driver_read`, which is `0x80` bytes total.

**`Code:`:**
A hex dump of the machine instructions around the faulting instruction. The crashing instruction is marked with `<` in the decoded output from `decode_stacktrace.sh`.

**Registers:**
- `CR2`: For page faults, contains the faulting virtual address. This is what was dereferenced.
- `RDI` on x86-64: first argument to the function (often `this` pointer, struct pointer, etc.).
- `RAX`: return value register, often 0 (NULL) when the crash is a NULL deref after a failed allocation.

**`Call Trace`:**
The stack frames at the time of the crash, most recent first. Read from top to bottom = crash site → caller → caller's caller → ... → entry point.

---

## addr2line: Resolving Addresses to Source

`addr2line` converts a hex address to a file name and line number, given a binary with DWARF debug information.

**Requirements:**
- `CONFIG_DEBUG_INFO=y` in kernel config (produces DWARF in vmlinux)
- Unstripped `vmlinux` (not the compressed `vmlinuz` installed in `/boot`)
- The vmlinux must match the running kernel exactly (same build)

```bash
# Basic usage
addr2line -e vmlinux 0xffffffff8120ef35

# With function name (-f) and inlined frames (-i)
addr2line -e vmlinux -fi 0xffffffff8120ef35

# For a module symbol, use the module .ko file
addr2line -e drivers/my/my_driver.ko 0x24   # use offset, not absolute address

# Example output:
# my_driver_read
# drivers/my/my_driver.c:47
```

For module code, the address in the oops is relative to the module's load address, which varies each boot. Use the offset shown in the oops (`+0x24`) against the unstripped `.ko` file.

---

## scripts/decode_stacktrace.sh: Automated Decoding

The kernel tree includes a script that takes a raw oops from dmesg and resolves all addresses to `file:line` automatically, including handling modules, inlined functions, and the `Code:` disassembly.

```bash
# Basic usage (pipe dmesg through the script)
dmesg | ./scripts/decode_stacktrace.sh ./vmlinux

# If modules are loaded from a non-standard location
dmesg | ./scripts/decode_stacktrace.sh ./vmlinux /path/to/modules/

# Decode from a saved oops file
cat saved_oops.txt | ./scripts/decode_stacktrace.sh ./vmlinux

# The script also decodes the Code: hex dump into disassembly,
# marking the faulting instruction with an asterisk (*).
```

This is almost always preferable to running `addr2line` manually. The script handles:
- Kernel symbols (from vmlinux)
- Module symbols (from .ko files, auto-discovered)
- Inlined function chains
- Disassembly of the `Code:` bytes

---

## KASAN: Kernel Address SANitizer

KASAN is a dynamic memory safety checker. When enabled (`CONFIG_KASAN=y`), it instruments every memory access to detect:
- **Use-after-free**: Accessing memory after it was freed with `kfree()`
- **Out-of-bounds**: Reading or writing past the end of a slab allocation
- **Use-before-init**: Accessing stack variables before initialization (`CONFIG_KASAN_STACK=y`)
- **Global out-of-bounds**: Accessing past the end of global arrays

KASAN uses shadow memory (1/8 of the address space) to track which bytes are valid. When a violation is detected, it prints a detailed report and triggers an oops.

**Enabling KASAN:**
- `CONFIG_KASAN=y` (required)
- `CONFIG_KASAN_INLINE=y` (faster, larger kernel) or `CONFIG_KASAN_OUTLINE=y` (slower, smaller kernel)
- `CONFIG_KASAN_STACK=y` (detect stack use-before-init)
- Also enable `CONFIG_SLUB_DEBUG=y` for better allocation tracking

**Typical KASAN report:**

```
==================================================================
BUG: KASAN: use-after-free in my_function+0x42/0xa0 [my_module]
Read of size 8 at addr ffff8881003e4020 by task myprocess/1234

CPU: 2 PID: 1234 Comm: myprocess 5.15.0
Hardware name: ...

Call trace (the access):
 my_function+0x42/0xa0 [my_module]
 caller_function+0x1f/0x40
 ...

Allocated by task 1234:
 kzalloc+0x24/0x40
 my_alloc_function+0x33/0x80 [my_module]
 ...

Freed by task 5678:
 kfree+0x8c/0x1c0
 my_free_function+0x22/0x50 [my_module]
 ...

The buggy address ffff8881003e4020 belongs to the object at ffff8881003e4000
 which belongs to the cache my_struct of size 64
The buggy address is located 32 bytes inside of the freed 64-byte region

Memory state around the buggy address:
 ffff8881003e3f80: fc fc fc fc fc fc fc fc fc fc fc fc fc fc fc fc
 ffff8881003e4000: fa fa fa fa fa fa fa fa
>ffff8881003e4020: fa fa fa fa fa fa fa fa
                   ^
 ffff8881003e4040: fc fc fc fc fc fc fc fc
==================================================================
```

**Reading the report:**
1. The first `Call trace` shows the code that made the bad access.
2. `Allocated by task` shows where the memory was originally allocated — this tells you the type and purpose of the object.
3. `Freed by task` shows where and by whom the memory was freed — this is the premature free.
4. The memory state legend: `fa` = freed/poisoned SLAB_RED_ZONE, `fc` = slab padding, `00` = accessible, `f1`/`f2`/`f8` = stack red zones.

The fix is typically: either extend the lifetime of the object (don't free it until all users are done), or use reference counting, or fix a race condition causing double-free or premature free.

---

## kmemleak: Kernel Memory Leak Detector

kmemleak detects unreferenced kernel memory allocations — memory that was allocated but is no longer reachable through any pointer.

**Enabling:**
- `CONFIG_DEBUG_KMEMLEAK=y`
- `CONFIG_DEBUG_KMEMLEAK_AUTO_SCAN=y` (auto-scan every 10 minutes, recommended)

**Manual operation:**
```bash
# Trigger an immediate scan
echo scan > /sys/kernel/debug/kmemleak

# Read the current leak report
cat /sys/kernel/debug/kmemleak

# Clear the current list of reported leaks
echo clear > /sys/kernel/debug/kmemleak

# Disable kmemleak scanning (if it's causing too much overhead)
echo off > /sys/kernel/debug/kmemleak

# Minimize false positives by scanning twice (first scan marks, second confirms)
echo scan > /sys/kernel/debug/kmemleak
sleep 60
echo scan > /sys/kernel/debug/kmemleak
cat /sys/kernel/debug/kmemleak
```

**Reading kmemleak output:**
```
unreferenced object 0xffff8881003e4000 (size 64):
  comm "myprocess", pid 1234, jiffies 4294967295
  hex dump (first 32 bytes):
    00 00 00 00 00 00 00 00  00 00 00 00 00 00 00 00  ................
  backtrace:
    [<ffffffff812c3456>] kzalloc+0x24/0x40
    [<ffffffff8a123456>] my_alloc_function+0x33/0x80 [my_module]
    [<ffffffff8a123789>] my_init+0x45/0x100 [my_module]
    ...
```

The backtrace shows where the leaked memory was allocated. The fix is to add the corresponding `kfree()` in the correct cleanup path.

kmemleak has false positives (it may report memory that is actually reachable but through a pointer it cannot see, e.g., one stored in a hardware register or obtained through pointer arithmetic). Use `echo clear` after fixing confirmed leaks to avoid confusion.

---

## lockdep: Lock Dependency Validator

lockdep (`CONFIG_PROVE_LOCKING=y`) instruments every lock acquisition and release to build a graph of lock dependency chains. It detects:
- **Circular lock dependencies** (potential deadlocks) — even before they actually deadlock
- **Incorrect lock nesting** (taking a lock in an order that violates established rules)
- **Lock used in wrong context** (e.g., taking a sleeping lock in atomic/interrupt context)
- **Recursive locking** (taking a non-reentrant lock twice)

lockdep detects these conditions statically as the dependency graph is built — it does not require the actual deadlock to occur.

**Typical lockdep output:**
```
======================================================
WARNING: possible circular locking dependency detected
5.15.0 #1 Tainted: G        E
------------------------------------------------------
myprocess/1234 is trying to acquire lock:
ffffffff82345678 (&dev->mutex){+.+.}-{3:3}, at: my_function+0x42/0xa0

but task is already holding lock:
ffffffff82345690 (&bus->lock){+.+.}-{3:3}, at: bus_lock+0x1f/0x40

which lock already depends on the new lock.

the existing dependency chain (in reverse order) is:

-> #1 (&dev->mutex){+.+.}:
       lock_acquire+0xd5/0x3e0
       mutex_lock_nested+0x1c/0x20
       other_function+0x33/0x80

-> #0 (&bus->lock){+.+.}:
       lock_acquire+0xd5/0x3e0
       mutex_lock_nested+0x1c/0x20
       yet_another_function+0x22/0x50

other info that might help us debug this:
 Possible unsafe locking scenario:
       CPU0                    CPU1
       ----                    ----
  lock(&bus->lock);
                          lock(&dev->mutex);
                          lock(&bus->lock);   <-- blocked here
  lock(&dev->mutex);   <-- blocked here
```

**Reading a lockdep report:**
- The chain shows: "CPU0 takes bus->lock then dev->mutex, while CPU1 takes dev->mutex then bus->lock" — a classic ABBA deadlock pattern.
- The fix is to establish a global lock ordering and always acquire locks in the same order, or use `mutex_trylock()` with backoff, or restructure to avoid needing both locks simultaneously.

**Additional lockdep configs:**
- `CONFIG_PROVE_LOCKING=y` — the main lockdep feature
- `CONFIG_DEBUG_LOCKDEP=y` — extra lockdep self-checking (slower)
- `CONFIG_LOCK_STAT=y` — lock contention statistics

---

## RCU Stall Detection

RCU (Read-Copy-Update) requires that read-side critical sections are short and non-blocking. If a task holds an RCU read lock (or is in an RCU-protected region) for too long, the kernel detects a stall:

```
INFO: rcu_sched self-detected stall on CPU 2 (t=2101 jiffies g=1234 q=1000)
Task dump for CPU 2:
myprocess      R  running task     0  1234   1  0x00000000
Call Trace:
 my_long_function+0x42/0xa0 [my_module]
 ...
```

Common causes:
- A BPF program stuck in a loop with a long RCU critical section
- A task calling `schedule()` or `msleep()` inside an `rcu_read_lock()` section
- A spinlock held across a function that takes unbounded time
- A task with preemption disabled for too long (on `PREEMPT` kernels)

The stall threshold is configurable via `/sys/module/rcupdate/parameters/rcu_cpu_stall_timeout` (default: 21 seconds).

---

## Oops Type Reference

| Error Message | Likely Cause |
|---|---|
| `general protection fault` | Invalid memory access — null pointer, use-after-free, misaligned access, kernel accessing user memory without proper setup |
| `page fault` | Accessing an unmapped address, or accessing user memory from kernel without `copy_from_user()` / `access_ok()` |
| `divide error` | Division by zero in kernel code |
| `BUG: scheduling while atomic` | Called `schedule()`, `mutex_lock()`, `msleep()`, or similar sleeping function while in atomic context (interrupts disabled, spinlock held, RCU read lock, etc.) |
| `BUG: spinlock bad magic` | Lock corruption — the spinlock's magic field has been overwritten, indicating a buffer overflow or use-after-free corrupted a lock |
| `BUG: soft lockup` | A CPU has been stuck in kernel code (not sleeping) for more than 20 seconds without scheduling. Often an infinite loop or very long critical section. |
| `BUG: hard lockup` | A CPU has been stuck with interrupts disabled for more than 10 seconds. Usually a tight loop with local_irq_disable(). |
| `WARN_ON` / `WARNING:` | A non-fatal assertion failed. The kernel printed a backtrace but continued. These often indicate logic errors that will cause problems later. |
| `Kernel BUG at ...` | An explicit `BUG()` macro was reached — unconditionally fatal, always produces a panic or oops. |

---

## Saving Crash Dumps with kdump

kdump uses `kexec` to load a second "capture kernel" into reserved memory. When the main kernel panics, the capture kernel boots and saves a core dump of the crashed kernel's memory.

**Setup (Debian/Ubuntu):**
```bash
apt install kdump-tools linux-crashdump
# Edit /etc/default/kdump-tools to configure
systemctl enable kdump-tools
# Add crashkernel=256M to kernel command line and reboot
```

**Setup (RHEL/Fedora):**
```bash
dnf install kexec-tools
systemctl enable kdump
# Edit /etc/kdump.conf to set dump path and format
# Add crashkernel=auto to kernel command line and reboot
```

After a panic, the dump is saved to the configured path (often `/var/crash/`).

---

## The crash Utility

`crash` is an interactive debugger for kernel core dumps and live running kernels. It provides gdb-like access to kernel data structures.

**Installation:**
```bash
apt install crash      # Debian/Ubuntu
dnf install crash      # Fedora/RHEL
```

**Starting crash:**
```bash
# Analyze a crash dump from kdump
crash /usr/lib/debug/boot/vmlinux-$(uname -r) /var/crash/latest/vmcore

# Analyze a live running kernel (read-only)
crash /usr/lib/debug/boot/vmlinux-$(uname -r)

# With a custom vmlinux
crash /path/to/vmlinux /proc/vmcore
```

**Essential crash commands:**

```
bt          # Backtrace of the current (crashed) task
bt -a       # Backtrace of all tasks on all CPUs
bt <pid>    # Backtrace of a specific task by PID
bt -t       # Show timing information in backtrace

log         # Print the kernel message buffer (equivalent to dmesg)
log -m      # Print with message level indicators

ps          # List all processes (like ps aux)
ps -k       # Kernel threads only
ps <name>   # Find processes by name

vm <pid>    # Show virtual memory map for a process
vm          # VM info for the current task

task <pid>  # Print the task_struct for a process
struct task_struct <addr>  # Print a task_struct at an address

rd <addr>   # Read memory at address (8 bytes by default)
rd <addr> 16  # Read 16 words
wr <addr> <value>  # Write memory (live kernel only)

sym <addr>  # Resolve address to symbol
sym <name>  # Find address of symbol
sym -l      # List all symbols

files <pid>  # List open file descriptors for a process

net          # Network subsystem information
net -s       # Socket statistics

mod          # List loaded modules
mod -s <name> <path>  # Load symbols for a module

dis <function>    # Disassemble a function
dis <addr> 20     # Disassemble 20 instructions at address

struct <type> <addr>  # Print a kernel struct by type name and address
# Example:
struct inode ffff8881003e4000

list <struct>.<member> <start_addr>  # Walk a linked list
# Example: walk the task list
list task_struct.tasks init_task

whatis <type>   # Show struct definition
```

**Example crash session:**
```
crash> log | tail -30          # See what happened before the crash
crash> bt                      # Where did it crash?
crash> bt -a | grep "PID:"     # What were all tasks doing?
crash> ps | grep D             # Any tasks in uninterruptible sleep?
crash> files 1234              # What files did the crashing task have open?
crash> vm 1234                 # What was its memory map?
```

`crash` reads the `vmcore` file, which contains a snapshot of all physical memory at the time of the panic. This means you can examine the exact state of every kernel data structure — task lists, network buffers, inode caches, etc. — as they existed when the system crashed.
