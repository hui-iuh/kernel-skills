# CO-RE and BTF — Deep Dive

## What Problem CO-RE Solves

Before CO-RE, BPF programs were compiled against specific kernel headers and broke silently on other kernel versions because struct field offsets changed. For example:

- `task_struct->state` was renamed to `task_struct->__state` in kernel 5.14
- `mm_struct->mmap_sem` was renamed to `mm_struct->mmap_lock` in 5.8
- `get_user_pages()` signature changed in 5.9

A BPF program accessing `task->state` on kernel 5.14+ would silently read the wrong field.

**CO-RE (Compile Once, Run Everywhere)** solves this by:
1. Compiling the BPF program with type information (BTF)
2. At load time, the kernel's BTF describes the actual struct layout
3. libbpf patches field offsets at load time to match the running kernel

The program accesses the right field regardless of kernel version.

---

## BTF (BPF Type Format)

BTF is a compact type information format embedded in BPF objects and the kernel.

**Kernel BTF:** `/sys/kernel/btf/vmlinux` — describes all kernel types
**Module BTF:** `/sys/kernel/btf/<module_name>` — types for kernel modules

**Check if BTF is available:**
```bash
ls -la /sys/kernel/btf/vmlinux
# Should exist on kernels >= 5.2 with CONFIG_DEBUG_INFO_BTF=y
```

**Check kernel config:**
```bash
grep CONFIG_DEBUG_INFO_BTF /boot/config-$(uname -r)
# CONFIG_DEBUG_INFO_BTF=y  ← required for CO-RE
```

---

## Generating vmlinux.h

`vmlinux.h` contains ALL kernel types from BTF in a single header:

```bash
bpftool btf dump file /sys/kernel/btf/vmlinux format c > vmlinux.h
```

This replaces all `#include <linux/*.h>` includes. The file is typically 3-5MB.

**In Makefile:**
```makefile
vmlinux.h: /sys/kernel/btf/vmlinux
    bpftool btf dump file $< format c > $@

my_prog.bpf.o: my_prog.bpf.c vmlinux.h
    clang -O2 -target bpf -D__TARGET_ARCH_$(ARCH) \
        -I. -I/usr/include/bpf \
        -c $< -o $@
```

---

## CO-RE Read Macros

### BPF_CORE_READ — read a field safely

```c
// Reads task->mm->total_vm in a CO-RE-safe way
// Equivalent to: task->mm->total_vm but with offset patching
unsigned long total_vm = BPF_CORE_READ(task, mm, total_vm);

// For array access:
u8 byte = BPF_CORE_READ(skb, cb[0]);

// Returns the value (not a pointer)
```

### BPF_CORE_READ_INTO — read into an existing variable

```c
u64 start;
BPF_CORE_READ_INTO(&start, task, mm, start_brk);
// Equivalent to: start = task->mm->start_brk
```

### BPF_CORE_READ_STR_INTO — safe string copy

```c
char comm[TASK_COMM_LEN];
BPF_CORE_READ_STR_INTO(&comm, task, comm);
// Equivalent to: memcpy(comm, task->comm, TASK_COMM_LEN) with offset patching
```

### BPF_CORE_READ_BITFIELD / BPF_CORE_READ_BITFIELD_PROBED — bitfield access

```c
// For bitfield members: task_struct has several packed bitfields
u32 flags;
BPF_CORE_READ_BITFIELD_PROBED(task, flags, &flags);
```

---

## Feature Detection with bpf_core_field_exists

Check if a field exists at compile time (resolved at load time):

```c
// task_struct->state was renamed to __state in 5.14
if (bpf_core_field_exists(struct task_struct, __state)) {
    // Running on kernel >= 5.14
    u32 state = BPF_CORE_READ(task, __state);
} else {
    // Running on kernel < 5.14
    u32 state = BPF_CORE_READ(task, state);
}
```

**Check for type existence:**
```c
// Check if a struct type exists in this kernel
if (bpf_core_type_exists(struct trace_event_raw_sched_switch)) {
    // Type available, use it
}
```

**Check enum value existence:**
```c
if (bpf_core_enum_value_exists(enum bpf_map_type, BPF_MAP_TYPE_RINGBUF)) {
    // Ringbuf available
}
```

---

## Compiler Flags for CO-RE

```makefile
BPF_CFLAGS = \
    -O2 \
    -target bpf \
    -D__TARGET_ARCH_x86 \   # or arm64, etc.
    -mcpu=v3 \              # BPF ISA version (v3 for 5.1+, v4 for 6.0+)
    -I. \                    # for vmlinux.h
    -I$(LIBBPF_INCLUDE) \   # for bpf/bpf_helpers.h
    -g \                    # debug info for BTF generation
    -Wall -Wno-unused-value
```

**Architecture detection:**
```makefile
ARCH := $(shell uname -m | sed 's/x86_64/x86/' | sed 's/aarch64/arm64/')
```

---

## BTF Inspection with bpftool

```bash
# Dump all types from kernel BTF
bpftool btf dump file /sys/kernel/btf/vmlinux

# Find a specific type
bpftool btf dump file /sys/kernel/btf/vmlinux | grep -A 20 "task_struct"

# Show BTF from a loaded BPF object
bpftool btf dump id $(bpftool prog show | grep my_prog | awk '{print $NF}')

# Show BTF embedded in a .o file
bpftool btf dump file my_prog.bpf.o

# Show type by ID
bpftool btf dump file /sys/kernel/btf/vmlinux id 123
```

---

## CO-RE Relocation Types

When libbpf loads a BPF object with CO-RE, it processes relocation records:

| Relocation Type | What it does |
|---|---|
| `FIELD_BYTE_OFFSET` | Patches field offset (most common) |
| `FIELD_BYTE_SIZE` | Patches field size |
| `FIELD_EXISTS` | Patches a boolean constant: 1 if field exists |
| `FIELD_SIGNED` | 1 if field is signed |
| `FIELD_LSHIFT_U64` | Bitfield extraction helpers |
| `FIELD_RSHIFT_U64` | Bitfield extraction helpers |
| `TYPE_ID_LOCAL` | Type ID in local BTF |
| `TYPE_ID_TARGET` | Type ID in target kernel BTF |
| `TYPE_EXISTS` | 1 if type exists in target |
| `ENUMVAL_EXISTS` | 1 if enum value exists |
| `ENUMVAL_VALUE` | Patches enum value to target's value |

---

## vmlinux.h vs Individual Kernel Headers

| | `vmlinux.h` (CO-RE) | Individual kernel headers |
|---|---|---|
| Portability | ✅ Works across kernel versions | ❌ Tied to compile-time kernel |
| Setup | Generate once per machine | Need kernel-headers package |
| Accuracy | ✅ From running kernel's BTF | ⚠️ May differ from runtime |
| Size | ~3-5 MB | Many small files |
| Types | All kernel types | Only what you include |
| Recommendation | **Always prefer** | Only for pre-5.2 kernels |

---

## Common CO-RE Pitfalls

### 1. Mixing vmlinux.h with kernel headers
```c
// WRONG — duplicate type definitions cause compile errors
#include "vmlinux.h"
#include <linux/sched.h>  // ← don't include kernel headers with vmlinux.h
```

### 2. Direct struct field access instead of BPF_CORE_READ
```c
// WRONG — not CO-RE safe, accesses compile-time offset
struct task_struct *task = bpf_get_current_task_btf();
u32 pid = task->pid;  // ← not a CO-RE relocation

// CORRECT
u32 pid = BPF_CORE_READ(task, pid);
```

Exception: Cast context types. The program context (`struct pt_regs *ctx`) is accessed directly — it's provided by the kernel, not a CO-RE struct.

### 3. Forgetting `__TARGET_ARCH_*` define

Without the architecture define, architecture-specific helpers like `PT_REGS_PARM1` won't work:
```makefile
-D__TARGET_ARCH_$(ARCH)
```

### 4. Not generating vmlinux.h for the target system

If your BPF program will run on a different machine, you need that machine's `vmlinux.h`, not your development machine's.
