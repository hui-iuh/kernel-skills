# eBPF Development Skill

## When This Skill Applies

Load this skill when the conversation involves:
- Writing BPF programs (`.bpf.c` files)
- Using libbpf, bpftrace, or bcc
- Understanding BPF verifier errors
- BTF, CO-RE, or `vmlinux.h`
- BPF map types, program types, or helper functions
- BPF skeletons or the libbpf lifecycle
- Any `SEC()` annotation or `bpf_helpers.h` usage

## Version Notes — CRITICAL

**Always confirm or ask for the kernel version before giving API-specific advice.**

Default assumptions when no version is stated:
- LTS kernels in active use: **5.15**, **6.1**, **6.6** (as of 2026)
- Target the lowest common denominator (5.15) unless the user confirms a newer kernel

Key version-gated features:
- **Ringbuf** (`BPF_MAP_TYPE_RINGBUF`): requires kernel **5.8+** — use `perf_event_array` as fallback
- **fentry/fexit**: requires kernel **5.5+** with BTF
- **CO-RE**: requires kernel **5.2+** with `CONFIG_DEBUG_INFO_BTF=y`
- **BPF LSM**: requires kernel **5.7+** with `CONFIG_BPF_LSM=y`
- **`bpf_timer`**: kernel **5.15+**
- **`sched_ext`** (BPF scheduler): kernel **6.11+**

See `references/bpf-version-compat.md` for the full compatibility table.

---

## The CO-RE Development Model

Modern eBPF uses **CO-RE** (Compile Once, Run Everywhere). The critical rule:

> **Do NOT mix kernel headers with CO-RE headers.** You use ONE of these two approaches.

### Approach 1: CO-RE (recommended)
```c
// These three headers are the ONLY includes needed for most BPF programs
#include "vmlinux.h"          // All kernel types (generated from BTF)
#include <bpf/bpf_helpers.h>  // Helper definitions (maps, programs)
#include <bpf/bpf_core_read.h> // CO-RE read macros
```

**Generate `vmlinux.h`:**
```bash
bpftool btf dump file /sys/kernel/btf/vmlinux format c > vmlinux.h
```

`vmlinux.h` contains ALL kernel types. With CO-RE, field offsets are resolved at load time against the running kernel's BTF, so the binary works across kernel versions.

### Approach 2: Classic (non-portable, avoid for new code)
```c
#include <linux/bpf.h>
#include <linux/ptrace.h>
// ... many other kernel headers
```

Only use this for kernels without BTF support (<5.2) or when CO-RE cannot be used.

---

## Program Type → SEC() → Context Type Mapping

| Program Type | SEC() annotation | Context struct | Notes |
|---|---|---|---|
| kprobe (function entry) | `SEC("kprobe/function_name")` | `struct pt_regs *ctx` | Use `BPF_KPROBE` macro instead |
| kretprobe (function return) | `SEC("kretprobe/function_name")` | `struct pt_regs *ctx` | Use `BPF_KRETPROBE` macro |
| fentry (kernel 5.5+) | `SEC("fentry/function_name")` | typed args directly | Preferred over kprobe when available |
| fexit (kernel 5.5+) | `SEC("fexit/function_name")` | typed args + retval | Preferred over kretprobe |
| tracepoint | `SEC("tp/subsystem/event_name")` | `struct trace_event_raw_*` | Stable ABI, preferred for tracepoints |
| raw tracepoint | `SEC("raw_tp/event_name")` | `struct bpf_raw_tracepoint_args *` | Lower overhead, less stable |
| XDP | `SEC("xdp")` | `struct xdp_md *` | Network packet processing at driver layer |
| TC (traffic control) | `SEC("tc")` | `struct __sk_buff *` | Ingress/egress packet processing |
| socket filter | `SEC("socket")` | `struct __sk_buff *` | Attach to socket with `setsockopt` |
| LSM | `SEC("lsm/hook_name")` | hook-specific args | Requires `CONFIG_BPF_LSM`, kernel 5.7+ |
| cgroup/skb | `SEC("cgroup_skb/ingress")` | `struct __sk_buff *` | Per-cgroup network policy |
| perf_event | `SEC("perf_event")` | `struct bpf_perf_event_data *` | Hardware/software perf events |
| uprobe | `SEC("uprobe/binary:function")` | `struct pt_regs *ctx` | Userspace probes |
| USDT | `SEC("usdt/binary:provider:probe")` | `struct pt_regs *ctx` | Userspace static tracepoints |

**Critical:** The context type is determined by the program type. Using the wrong type causes verifier rejection.

---

## The `BPF_KPROBE` Macro (Use This, Not Raw pt_regs)

For kprobes, **always use `BPF_KPROBE`** instead of raw `pt_regs` access:

```c
// WRONG — non-portable, architecture-specific
SEC("kprobe/__x64_sys_openat")
int kprobe_openat(struct pt_regs *ctx) {
    int dfd = PT_REGS_PARM1(ctx);  // x86-specific
    ...
}

// CORRECT — portable via CO-RE
SEC("kprobe/sys_openat")
int BPF_KPROBE(kprobe_openat, int dfd, const char __user *filename, int flags) {
    // args are correctly extracted for any architecture
    bpf_printk("openat: dfd=%d flags=%d\n", dfd, flags);
    return 0;
}
```

`BPF_KPROBE(func_name, arg1_type arg1, arg2_type arg2, ...)` wraps the function and provides properly typed arguments.

---

## Map Declaration Syntax

BPF maps use BTF-defined declarations in the `.maps` section:

```c
// Hash map: pid → count
struct {
    __uint(type, BPF_MAP_TYPE_HASH);
    __uint(max_entries, 1024);
    __type(key, u32);           // key type
    __type(value, u64);         // value type
} pid_count SEC(".maps");

// Ring buffer (kernel 5.8+, preferred output channel)
struct {
    __uint(type, BPF_MAP_TYPE_RINGBUF);
    __uint(max_entries, 256 * 1024);  // size in bytes, must be power of 2
} events SEC(".maps");

// Per-CPU array (avoid false sharing)
struct {
    __uint(type, BPF_MAP_TYPE_PERCPU_ARRAY);
    __uint(max_entries, 1);
    __type(key, u32);
    __type(value, u64);
} counters SEC(".maps");

// LRU hash (auto-evicts least recently used)
struct {
    __uint(type, BPF_MAP_TYPE_LRU_HASH);
    __uint(max_entries, 4096);
    __type(key, u32);
    __type(value, struct my_data);
} lru_map SEC(".maps");
```

See `references/map-types.md` for all map types.

---

## Output Channel: Ringbuf vs Perf Event Array

### Ringbuf (preferred, kernel 5.8+)

```c
// In .bpf.c
struct event {
    u32 pid;
    u64 ts;
    char comm[16];
};

struct {
    __uint(type, BPF_MAP_TYPE_RINGBUF);
    __uint(max_entries, 256 * 1024);
} events SEC(".maps");

SEC("kprobe/sys_execve")
int BPF_KPROBE(trace_execve) {
    struct event *e = bpf_ringbuf_reserve(&events, sizeof(*e), 0);
    if (!e) return 0;

    e->pid = bpf_get_current_pid_tgid() >> 32;
    e->ts = bpf_ktime_get_ns();
    bpf_get_current_comm(e->comm, sizeof(e->comm));

    bpf_ringbuf_submit(e, 0);
    return 0;
}
```

Ringbuf advantages over perf_event_array:
- No per-CPU complexity in userspace
- Automatic memory ordering
- `bpf_ringbuf_reserve()` + `bpf_ringbuf_submit()` — no memcpy
- Reliable even under high load

### Perf Event Array (fallback for pre-5.8 kernels)

```c
struct {
    __uint(type, BPF_MAP_TYPE_PERF_EVENT_ARRAY);
    __uint(key_size, sizeof(u32));
    __uint(value_size, sizeof(u32));
} events SEC(".maps");

SEC("kprobe/sys_execve")
int trace_execve(struct pt_regs *ctx) {
    struct event e = {};
    e.pid = bpf_get_current_pid_tgid() >> 32;
    bpf_perf_event_output(ctx, &events, BPF_F_CURRENT_CPU,
                          &e, sizeof(e));
    return 0;
}
```

See `examples/ringbuf-compat.bpf.h` for a compatibility header that works on both.

---

## CO-RE Field Access Patterns

Reading kernel struct fields safely across kernel versions:

```c
// Simple field read — use BPF_CORE_READ, not direct dereference
struct task_struct *task = bpf_get_current_task_btf();
u32 pid = BPF_CORE_READ(task, pid);   // reads task->pid
u32 tgid = BPF_CORE_READ(task, tgid); // this is the POSIX PID

// Nested field read
u64 start_time = BPF_CORE_READ(task, mm, start_brk);

// Read into a buffer
char comm[16];
BPF_CORE_READ_STR_INTO(&comm, task, comm);

// Check if field exists (conditional compilation)
if (bpf_core_field_exists(struct task_struct, __state)) {
    // kernel >= 5.14
    u32 state = BPF_CORE_READ(task, __state);
} else {
    // kernel < 5.14
    u32 state = BPF_CORE_READ(task, state);
}
```

**NEVER** do `task->pid` directly in BPF programs — always use `BPF_CORE_READ`.

---

## Skeleton Lifecycle (libbpf Userspace)

```c
#include "my_program.skel.h"  // generated by bpftool gen skeleton

int main(void) {
    struct my_program_bpf *skel;
    int err;

    // 1. Open: parse BPF object, don't load yet
    skel = my_program_bpf__open();
    if (!skel) { /* handle error */ }

    // 2. Configure before load (set map sizes, program options)
    skel->rodata->my_pid = getpid();  // set read-only data

    // 3. Load: verify and load all programs and maps into kernel
    err = my_program_bpf__load(skel);
    if (err) { /* handle error */ }

    // 4. Attach: attach programs to their hooks
    err = my_program_bpf__attach(skel);
    if (err) { /* handle error */ }

    // 5. Event loop: process events
    struct ring_buffer *rb = ring_buffer__new(
        bpf_map__fd(skel->maps.events),
        handle_event, NULL, NULL);

    while (!exiting)
        ring_buffer__poll(rb, 100 /* timeout ms */);

    // 6. Cleanup
    ring_buffer__free(rb);
    my_program_bpf__destroy(skel);
    return 0;
}
```

Generate the skeleton:
```bash
bpftool gen skeleton my_program.bpf.o name my_program > my_program.skel.h
```

---

## Top 5 Verifier Errors and Fixes

### 1. Unbounded loop / too many instructions
```
BPF program is too large. Processed 1000001 insns (limit is 1000000)
```
**Fix:** Add a bound to loops. Use `#pragma unroll` for small fixed iterations. Break complex loops into tail calls.
```c
// Wrong
for (int i = 0; i < n; i++) { ... }  // n is not a constant

// Correct
for (int i = 0; i < MAX_ITER && i < n; i++) { ... }  // bounded
```

### 2. Null pointer dereference
```
R1 type=map_value_or_null expected=map_value
```
**Fix:** Always check map lookups for NULL before dereferencing.
```c
u64 *val = bpf_map_lookup_elem(&my_map, &key);
if (!val) return 0;  // MUST check before use
*val += 1;
```

### 3. Stack overflow (>512 bytes)
```
Looks like the BPF stack limit of 512 bytes is exceeded
```
**Fix:** Move large structs to a per-CPU array map (used as a scratch buffer):
```c
struct {
    __uint(type, BPF_MAP_TYPE_PERCPU_ARRAY);
    __uint(max_entries, 1);
    __type(key, u32);
    __type(value, struct large_struct);
} scratch SEC(".maps");

// In program:
u32 key = 0;
struct large_struct *buf = bpf_map_lookup_elem(&scratch, &key);
if (!buf) return 0;
// use buf instead of stack allocation
```

### 4. Invalid memory access (out-of-bounds)
```
invalid access to map value, value_size=8 off=8 size=4
```
**Fix:** Ensure all memory accesses are within bounds. Add explicit bounds checks before variable-length reads.

### 5. Unreachable code / register type mismatch
```
R0 !read_ok
```
**Fix:** Ensure all code paths set a return value. Check that the return type matches what the program type expects (XDP returns `XDP_PASS/DROP/TX/REDIRECT`, kprobes return 0).

See `references/verifier-constraints.md` for the complete verifier guide.

---

## Common Helper Functions

```c
// Process/thread identification
u64 pid_tgid = bpf_get_current_pid_tgid();
u32 tgid = pid_tgid >> 32;   // POSIX PID (process)
u32 tid = (u32)pid_tgid;     // thread ID

u64 uid_gid = bpf_get_current_uid_gid();
u32 uid = (u32)uid_gid;

// Time
u64 ns = bpf_ktime_get_ns();      // monotonic, from boot
u64 boot_ns = bpf_ktime_get_boot_ns(); // includes suspend time (5.7+)

// Process name
char comm[TASK_COMM_LEN];
bpf_get_current_comm(comm, sizeof(comm));

// Kernel task struct (CO-RE)
struct task_struct *task = bpf_get_current_task_btf();  // returns typed ptr

// Userspace memory read (must use bpf_probe_read_user, not direct deref)
char buf[256];
bpf_probe_read_user_str(buf, sizeof(buf), user_ptr);

// Kernel memory read
bpf_probe_read_kernel(&dst, sizeof(dst), src_kernel_ptr);

// Logging (for debugging only, high overhead)
bpf_printk("pid=%d comm=%s\n", tgid, comm);  // visible in /sys/kernel/tracing/trace_pipe
```

---

## Reference Files

- `references/map-types.md` — All BPF map types with use cases
- `references/program-types.md` — Full program type reference with attach methods
- `references/helpers-reference.md` — Complete helper function reference
- `references/verifier-constraints.md` — Verifier rules, limits, and common errors
- `references/co-re-btf.md` — CO-RE and BTF deep dive
- `references/libbpf-api.md` — libbpf API reference and lifecycle
- `references/bpf-version-compat.md` — BPF feature availability by kernel version

## Examples

- `examples/minimal-kprobe.bpf.c` — Minimal working kprobe BPF program
- `examples/minimal-kprobe.c` — Corresponding libbpf userspace loader
- `examples/ringbuf-compat.bpf.h` — Compatibility header for ringbuf/perf_event_array
