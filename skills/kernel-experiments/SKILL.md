# Kernel Experiments Skill

## When This Skill Applies

Load this skill when the conversation involves:
- Testing kernel changes in a safe environment (QEMU VM)
- Measuring kernel performance with hardware counters or tracing
- Running BPF experiments: loading programs, inspecting maps, probing features
- Setting up a QEMU virtual machine for kernel development
- Writing or loading out-of-tree kernel modules
- Using `bpftool`, `bpftrace`, `ftrace`, or `perf` for kernel introspection
- Iterating on kernel patches without rebooting the development host
- Debugging crashes, panics, or unexpected kernel behavior in a sandbox

---

## Minimal QEMU VM Setup

QEMU lets you boot a custom kernel binary directly, without installing it on your machine. The minimum required pieces are:

1. **`bzImage`** — the compressed kernel image, found at `arch/x86/boot/bzImage` after `make bzImage`
2. **Root filesystem** — a disk image containing `/init` or enough of a userland to run commands (BusyBox is sufficient)
3. **Virtio console** — pass `console=ttyS0` on the kernel command line so kernel output appears in the terminal

### Minimal boot command

```bash
qemu-system-x86_64 \
    -kernel bzImage \
    -append "console=ttyS0 root=/dev/sda rw nokaslr" \
    -drive file=rootfs.img,format=raw \
    -serial stdio \
    -nographic \
    -m 512M \
    -cpu host -enable-kvm \
    -smp 2
```

Key flags:
- `-kernel bzImage` — boot this kernel directly, bypassing any bootloader
- `-append "..."` — the kernel command line; `console=ttyS0` is essential for `-nographic` mode
- `-nographic` — no GUI window; all I/O goes through the terminal
- `-cpu host -enable-kvm` — use KVM acceleration (requires `/dev/kvm`); dramatically faster than software emulation
- `nokaslr` — disable KASLR so addresses in `dmesg` and `kallsyms` match debug symbols

See `references/qemu-setup.md` for the complete setup guide including rootfs creation, 9P file sharing, and debugging options.

---

## Kernel Module Development Workflow

Out-of-tree modules are the fastest way to add kernel code without rebuilding the entire kernel. The workflow is:

### 1. Write the module

Every module needs at minimum: a `module_init` function, a `module_exit` function, and `MODULE_LICENSE("GPL")`.

```c
#include <linux/module.h>
#include <linux/kernel.h>
#include <linux/init.h>

MODULE_LICENSE("GPL");
MODULE_AUTHOR("Your Name");
MODULE_DESCRIPTION("What this module does");

static int __init my_module_init(void) {
    pr_info("my_module: loaded\n");
    return 0;
}

static void __exit my_module_exit(void) {
    pr_info("my_module: unloaded\n");
}

module_init(my_module_init);
module_exit(my_module_exit);
```

### 2. Out-of-tree Makefile

```makefile
obj-m += my_module.o

KDIR ?= /lib/modules/$(shell uname -r)/build

all:
    make -C $(KDIR) M=$(PWD) modules

clean:
    make -C $(KDIR) M=$(PWD) clean
```

`KDIR` points to the kernel build tree. On a standard distro, `/lib/modules/$(uname -r)/build` is a symlink to the headers package. For a custom kernel, point it at the source tree where you ran `make`.

### 3. Build, load, test, unload

```bash
make                        # build my_module.ko
sudo insmod my_module.ko    # load into running kernel
dmesg | tail -5             # see "my_module: loaded"
# ... do your testing ...
sudo rmmod my_module        # unload
dmesg | tail -5             # see "my_module: unloaded"
```

Use `scripts/build-module.sh` and `scripts/load-module.sh` to automate this loop.

See `references/module-development.md` for the complete guide including module parameters, symbol exports, and common error fixes.

---

## bpftool Usage

`bpftool` is the Swiss Army knife for inspecting BPF state in a running kernel.

### Essential commands

```bash
# List everything currently loaded
bpftool prog list           # all BPF programs
bpftool map list            # all BPF maps
bpftool link list           # all active BPF link attachments
bpftool btf list            # all BTF objects

# Inspect a program (use the id from prog list)
bpftool prog show id 42
bpftool prog dump xlated id 42    # BPF bytecode (disassembled)
bpftool prog dump jited id 42     # JIT-compiled native code

# Generate vmlinux.h for CO-RE development
bpftool btf dump file /sys/kernel/btf/vmlinux format c > vmlinux.h

# Probe what BPF features the running kernel supports
bpftool feature probe

# Generate a skeleton header for a compiled BPF object
bpftool gen skeleton my_prog.bpf.o name my_prog > my_prog.skel.h

# Inspect a map's contents
bpftool map dump id 17
bpftool map lookup id 17 key 0 0 0 1    # key as raw hex bytes

# Show XDP and TC programs attached to network devices
bpftool net list
```

See `references/bpftool-guide.md` for the complete command reference covering map updates, cgroup operations, perf attachments, and pinning.

---

## bpftrace One-liners

`bpftrace` is ideal for quick, ad-hoc kernel tracing without writing a full BPF program.

```bash
# Trace all execve calls with process name and arguments
bpftrace -e 'tracepoint:syscalls:sys_enter_execve { printf("%s %s\n", comm, str(args->filename)); }'

# Count syscalls by process name (print on Ctrl-C)
bpftrace -e 'tracepoint:raw_syscalls:sys_enter { @[comm] = count(); }'

# Measure read() latency (histogram in microseconds)
bpftrace -e 'kprobe:vfs_read { @start[tid] = nsecs; }
             kretprobe:vfs_read /@start[tid]/ {
               @us = hist((nsecs - @start[tid]) / 1000);
               delete(@start[tid]);
             }'

# Trace page faults with PID and address
bpftrace -e 'tracepoint:exceptions:page_fault_user { printf("pid=%d addr=0x%lx\n", pid, args->address); }'

# Profile CPU usage (99Hz sampling, stack traces)
bpftrace -e 'profile:hz:99 { @[kstack] = count(); }'

# Trace kernel memory allocations over 4KB
bpftrace -e 'tracepoint:kmem:kmalloc /args->bytes_alloc > 4096/ {
               printf("pid=%d size=%lu\n", pid, args->bytes_alloc);
             }'

# Show TCP connection attempts
bpftrace -e 'kprobe:tcp_connect { printf("pid=%d comm=%s\n", pid, comm); }'

# List available tracepoints matching a pattern
bpftrace -l 'tracepoint:sched:*'
bpftrace -l 'kprobe:tcp_*'
```

---

## When to Use Which Tool

Choosing the right tool avoids overcomplicating simple questions:

| Situation | Best tool | Why |
|---|---|---|
| Quick "what is happening?" question | **bpftrace** | One-liner, no compilation, immediate output |
| Production monitoring / always-on tracing | **BPF + libbpf** | Full control, efficient, deployable binary |
| Function-level tracing without coding | **ftrace** | Built into every kernel, no dependencies |
| Hardware counters, CPU profiling, flamegraphs | **perf** | Direct access to PMUs; `perf record`/`report`/`script` |
| Inspect loaded BPF programs and maps | **bpftool** | The only tool designed for this |
| Scheduler and latency analysis | **perf** + `perf sched` | Precise scheduling event recording |
| Testing a kernel patch in isolation | **QEMU** | Safe, repeatable, won't crash the host |
| Adding new kernel functionality | **kernel module** | Fastest path to in-kernel code |

### bpftrace vs BPF + libbpf

Use **bpftrace** when:
- You need an answer in under two minutes
- The program fits in a few lines
- You are exploring and don't yet know exactly what to measure

Use **BPF + libbpf** when:
- You need the program to run continuously in production
- You need userspace logic (aggregation, storage, control plane)
- You need features not exposed in bpftrace (ringbuf, BTF skeletons, complex maps)
- Performance matters enough to warrant a compiled binary

### ftrace

ftrace lives at `/sys/kernel/tracing/` (or `/sys/kernel/debug/tracing/`). It requires no tools installed beyond `echo` and `cat`. Key interfaces:

```bash
# Trace a specific function
echo function > /sys/kernel/tracing/current_tracer
echo tcp_sendmsg > /sys/kernel/tracing/set_ftrace_filter
echo 1 > /sys/kernel/tracing/tracing_on
cat /sys/kernel/tracing/trace_pipe   # stream output
echo 0 > /sys/kernel/tracing/tracing_on

# Function graph (shows call tree with latency)
echo function_graph > /sys/kernel/tracing/current_tracer
echo do_sys_open > /sys/kernel/tracing/set_graph_function
```

### perf

```bash
# Record a CPU profile for 10 seconds, then generate a flamegraph
perf record -F 99 -a -g -- sleep 10
perf script | stackcollapse-perf.pl | flamegraph.pl > flame.svg

# Count hardware events for a command
perf stat -e cycles,instructions,cache-misses ls /proc

# Trace specific events with call stacks
perf record -e sched:sched_switch -a -g -- sleep 5
perf report --stdio
```

---

## Reference Files and Scripts

### References

- `references/qemu-setup.md` — Complete QEMU kernel testing guide: rootfs, 9P sharing, debug options, snapshots
- `references/module-development.md` — Out-of-tree module guide: templates, parameters, cross-compilation, error fixes
- `references/bpftool-guide.md` — Full bpftool command reference: prog, map, btf, link, cgroup, net, perf

### Scripts

- `scripts/qemu-boot.sh` — Boot a kernel in QEMU with KVM detection and optional 9P host sharing
- `scripts/build-module.sh` — Build an out-of-tree module against the running or a specified kernel
- `scripts/load-module.sh` — Load a `.ko` file and watch `dmesg` output in real time
