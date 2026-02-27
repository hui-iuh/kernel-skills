# Skill: Kernel Source Navigation

## When This Skill Applies

Use this skill when:
- Reading or exploring Linux kernel source code
- Asked "what does this macro do?" or "what does this annotation mean?"
- Navigating unfamiliar kernel subsystems (networking, memory management, filesystems, etc.)
- Tracing the implementation of a system call or kernel interface
- Understanding how kernel data structures relate to each other
- Decoding kernel-specific idioms that differ from standard C conventions

This skill provides a working mental model of how the kernel codebase is organized, what its common annotations and macros mean, and how to efficiently find what you need.

---

## Sparse Annotations

The kernel uses a static analysis tool called **sparse** (invoked via `make C=1`) to catch type errors that the C compiler alone cannot detect. Sparse understands special annotations that mark pointer "address spaces."

### `__user`

Marks a pointer to **userspace memory**. The kernel and userspace live in different virtual address spaces; on most architectures, directly dereferencing a `__user` pointer from kernel context is incorrect and potentially exploitable.

```c
long sys_read(unsigned int fd, char __user *buf, size_t count);
```

Accessing `__user` memory requires `copy_from_user()` or `copy_to_user()` (or `get_user()`/`put_user()` for scalars). These functions validate the address and handle faults safely. Sparse will warn if you pass a `__user` pointer where a kernel pointer is expected, or vice versa.

### `__iomem`

Marks a pointer to **memory-mapped I/O** (MMIO) space. On some architectures (notably x86 with `CONFIG_X86_PAT`), MMIO regions have different caching semantics and must not be accessed with regular load/store instructions.

```c
void __iomem *base = ioremap(phys_addr, size);
u32 val = readl(base + OFFSET);
writel(new_val, base + OFFSET);
```

Always use `readb()`/`readw()`/`readl()`/`readq()` and `writeb()`/`writew()`/`writel()`/`writeq()`. The `ioread*`/`iowrite*` variants handle both MMIO and port I/O uniformly. Never dereference an `__iomem` pointer directly.

### `__rcu`

Marks a pointer that is **protected by RCU** (Read-Copy-Update). Reading an `__rcu` pointer without the proper RCU primitive is a data race.

```c
struct my_data __rcu *global_ptr;

/* Reader side */
rcu_read_lock();
struct my_data *p = rcu_dereference(global_ptr);
/* use p */
rcu_read_unlock();

/* Writer side */
struct my_data *new = kmalloc(...);
old = rcu_replace_pointer(global_ptr, new, lockdep_is_held(&my_lock));
synchronize_rcu();
kfree(old);
```

`rcu_dereference()` inserts the necessary memory barriers and tells sparse you accessed the pointer correctly. Sparse warns if you read an `__rcu` pointer without `rcu_dereference()`.

### `__percpu`

Marks a **per-CPU variable**. Each CPU has its own copy, eliminating contention.

```c
DEFINE_PER_CPU(unsigned long, my_counter);

/* Access */
this_cpu_inc(my_counter);
unsigned long val = this_cpu_read(my_counter);

/* With preemption disabled */
unsigned long *ptr = get_cpu_ptr(&my_counter);
(*ptr)++;
put_cpu_ptr(&my_counter);
```

`per_cpu_ptr(ptr, cpu)` accesses the copy for a specific CPU. Never access `__percpu` variables through a plain dereference.

### `__must_check`

Applied to a function's return type to indicate that **callers must check the return value**. Typically on functions that return error codes or pointers. The compiler (with `-Wunused-result`) and sparse both warn if the return value is discarded.

```c
int __must_check request_irq(unsigned int irq, ...);
void __iomem * __must_check ioremap(resource_size_t offset, ...);
```

### `__cold`

Marks a function as **rarely called** — typically error paths, initialization failures, and similar exceptional cases. The compiler moves cold functions to a separate ELF section (`.text.cold`), keeping the hot path's instruction cache footprint small. This also affects branch prediction: branches to `__cold` functions are implicitly predicted not-taken.

```c
static void __cold __init print_disabled_features(void)
{
    /* ... */
}
```

---

## Key Macros

### Branch Prediction: `likely()` / `unlikely()`

```c
if (unlikely(err))
    return err;

if (likely(page != NULL))
    /* fast path */
```

These expand to `__builtin_expect()`. Use `likely()` for the hot path condition and `unlikely()` for error checks. Overuse degrades performance by training the CPU branch predictor incorrectly — only use where profiling or obvious reasoning confirms the likely direction.

### Compile-Time Assertions: `BUILD_BUG_ON()`

```c
BUILD_BUG_ON(sizeof(struct my_packet) != 64);
BUILD_BUG_ON(ARRAY_SIZE(lookup_table) != NUM_OPCODES);
```

Causes a **compile error** if the condition is true. Zero runtime cost. Prefer this over runtime `BUG_ON()` whenever the condition is knowable at compile time. `BUILD_BUG_ON_ZERO(cond)` evaluates to `0` in an expression context, useful for macro assertions.

### Runtime Assertions: `WARN_ON()` vs `BUG_ON()`

```c
WARN_ON(refcount < 0);   /* prints stack trace, continues execution */
BUG_ON(ptr == NULL);     /* kernel panic — use sparingly */
BUG();                   /* unconditional panic */
```

`WARN_ON()` dumps a stack trace and increments the kernel's taint flag but **continues running**. It is appropriate when the condition indicates a bug but the system can limp along. `WARN_ON_ONCE()` suppresses repeated warnings for the same site.

`BUG_ON()` triggers a kernel panic. Reserve it for conditions where continued execution would cause data corruption. In most cases, `WARN_ON()` plus a safe return value is preferable.

### Volatile Reads and Writes: `READ_ONCE()` / `WRITE_ONCE()`

In lockless code, the compiler may legally:
- Cache a variable in a register and never re-read memory ("load tearing" issue)
- Split a 64-bit write into two 32-bit stores on 32-bit architectures ("store tearing")
- Reorder loads and stores relative to each other

`READ_ONCE(x)` and `WRITE_ONCE(x, val)` prevent these optimizations for a single access, without the full overhead of a memory barrier:

```c
/* Without READ_ONCE, compiler may read done only once and loop forever */
while (!READ_ONCE(done))
    cpu_relax();

/* Without WRITE_ONCE, a 64-bit write may be split, visible as two partial writes */
WRITE_ONCE(ptr->flags, new_flags);
```

These are essential for any shared variable accessed without a lock, including RCU readers, seqlocks, and polling loops. They do **not** provide ordering guarantees between accesses — use `smp_load_acquire()`/`smp_store_release()` or explicit barriers for ordering.

### Error Pointer Encoding: `IS_ERR()` / `PTR_ERR()` / `ERR_PTR()`

The kernel reserves the **last 4 KB of kernel virtual address space** (addresses `0xfffff000` to `0xffffffff` on 32-bit, or equivalent on 64-bit) for encoding error codes in pointers. This region is never validly mapped.

```c
struct file *f = filp_open(name, flags, mode);
if (IS_ERR(f)) {
    int err = PTR_ERR(f);   /* e.g., -ENOENT */
    return err;
}

/* Returning an error as a pointer */
return ERR_PTR(-ENOMEM);

/* Handles both NULL and error pointers */
if (IS_ERR_OR_NULL(p))
    ...
```

`ERR_PTR(e)` casts the negative errno to a pointer. `PTR_ERR(p)` casts back. `IS_ERR(p)` checks if the pointer falls in the error range (`(unsigned long)p >= (unsigned long)-MAX_ERRNO`). This idiom allows functions to return either a valid pointer or an error without an extra out-parameter.

---

## Subsystem Layout

| Directory | Contents |
|-----------|----------|
| `arch/` | Architecture-specific code: `arch/x86/`, `arch/arm64/`, `arch/riscv/`, etc. |
| `kernel/` | Core kernel: `kernel/sched/`, `kernel/time/`, `kernel/irq/`, `kernel/locking/`, `kernel/printk.c` |
| `mm/` | Memory management: `slub.c`, `vmalloc.c`, `mmap.c`, `page_alloc.c`, `swap.c`, `oom_kill.c` |
| `fs/` | VFS core (`fs/namei.c`, `fs/dcache.c`) + filesystems: `fs/ext4/`, `fs/xfs/`, `fs/btrfs/` |
| `net/` | Networking stack: `net/core/`, `net/ipv4/`, `net/ipv6/`, `net/socket.c`, `net/filter.c` |
| `drivers/` | Device drivers, organized by bus/type: `drivers/net/`, `drivers/block/`, `drivers/pci/` |
| `include/linux/` | Kernel-internal headers; the bulk of kernel API declarations |
| `include/uapi/linux/` | User-visible API headers: syscall numbers, ioctl codes, exported structs |
| `tools/` | Userspace tools: `tools/perf/`, `tools/bpf/`, `tools/testing/` |
| `samples/` | Sample code including BPF programs |
| `scripts/` | Build tooling: `checkpatch.pl`, `get_maintainer.pl`, `cscope.sh` |
| `Documentation/` | Kernel documentation: `Documentation/core-api/`, `Documentation/bpf/` |

See `references/subsystem-layout.md` for deeper coverage of each subsystem.

---

## Kconfig and `#ifdef CONFIG_*`

Every optional kernel feature is controlled by a **Kconfig symbol**. These are defined in `Kconfig` files throughout the tree and resolve to `CONFIG_FOO=y` (built-in), `CONFIG_FOO=m` (module), or unset (disabled) in the `.config` file.

In C code, the guarding pattern is:

```c
#ifdef CONFIG_CGROUPS
    /* ... code only compiled when cgroups enabled ... */
#endif

/* For module vs built-in distinction */
#if IS_ENABLED(CONFIG_FOO)   /* true for both =y and =m */
#if IS_BUILTIN(CONFIG_FOO)   /* true only for =y */
#if IS_MODULE(CONFIG_FOO)    /* true only for =m */
```

When a CONFIG is not set, the associated code is **compiled out entirely** — it contributes zero bytes to the kernel image. Kernel headers often provide empty stub functions under `#else` to allow call sites to compile cleanly without `#ifdef` clutter.

---

## Source Navigation Tools

### cscope

Generate a cscope database from the kernel source:

```sh
# Using the kernel's own script (respects arch, excludes non-relevant files)
make ARCH=x86 cscope

# Or manually
scripts/cscope.sh
```

Key cscope queries (prefix with `Ctrl-\` in vim):
- Find symbol definition (`s`)
- Find callers of a function (`c`)
- Find files including a header (`i`)

### ctags / etags

```sh
make tags    # generates tags file for vi/vim
make TAGS    # generates TAGS file for emacs
```

Both respect the current ARCH setting to exclude irrelevant architecture files.

### Elixir Cross-Reference

**[elixir.bootlin.com](https://elixir.bootlin.com)** provides a web-based cross-reference for multiple kernel versions. It is often faster than local tools for:
- Finding all usages of a symbol across the tree
- Navigating to a specific kernel version
- Sharing a permalink to a specific line of code

### `git log` and `git blame`

```sh
# Full history of a file, following renames
git log --follow -p -- fs/ext4/inode.c

# Who last changed a specific line
git blame -L 100,120 mm/slub.c

# When was a bug introduced (binary search)
git bisect start
git bisect bad HEAD
git bisect good v6.1
```

---

## Reference Files

- `references/sparse-annotations.md` — Complete sparse annotation reference
- `references/kernel-macros.md` — Important macro reference with examples
- `references/subsystem-layout.md` — Detailed subsystem directory guide
- `references/linked-list-patterns.md` — Kernel list, hlist, and RCU list patterns
