# Sparse Annotations Reference

Sparse is a semantic parser for C developed for the Linux kernel. It understands a set of annotations that the standard C compiler ignores, enabling detection of pointer type errors across address space boundaries, unchecked return values, and other kernel-specific hazards.

Run sparse against your code with:

```sh
make C=1 M=drivers/my/driver/   # check only changed/new files in a module
make C=2 M=drivers/my/driver/   # check all files in a module
make C=1                         # check all changed files in the full tree
```

Sparse must be installed and on `PATH`. On Debian/Ubuntu: `apt install sparse`.

---

## Address Space Annotations

These annotations define distinct "address spaces" that sparse tracks. Mixing pointers from different address spaces without explicit casts is a sparse warning.

### `__user`

**Marks a pointer to userspace virtual memory.**

```c
long sys_write(unsigned int fd, const char __user *buf, size_t count);
int copy_from_user(void *to, const void __user *from, unsigned long n);
```

Userspace and kernel space have separate page tables. A `__user` pointer is valid only in the process's address space, not the kernel's. Directly dereferencing a `__user` pointer:
- May page-fault in an unrecoverable way (the kernel address verification is bypassed)
- Is exploitable: an attacker can pass a kernel address, tricking the kernel into reading/writing its own memory

Always use:
- `copy_from_user(kernel_buf, user_ptr, size)` — copy from user to kernel
- `copy_to_user(user_ptr, kernel_buf, size)` — copy from kernel to user
- `get_user(val, user_ptr)` — read a single scalar from userspace
- `put_user(val, user_ptr)` — write a single scalar to userspace
- `strncpy_from_user()`, `strnlen_user()` for string operations

All return 0 on success, negative errno or byte-count-not-copied on failure. Always check.

Sparse violation example:
```c
/* BAD: sparse warns "incorrect type in assignment (different address spaces)" */
char *p = user_ptr;
```

### `__iomem`

**Marks a pointer to memory-mapped I/O (MMIO) space.**

```c
void __iomem *regs = ioremap(pci_resource_start(pdev, 0), resource_len);
u32 status = readl(regs + REG_STATUS);
writel(CMD_RESET, regs + REG_CONTROL);
iounmap(regs);
```

MMIO regions have device-specific caching and ordering semantics. On x86 with `CONFIG_X86_PAT`, MMIO regions are mapped uncacheable (UC) or write-combining (WC). Accessing them via regular load/store instructions may:
- Read stale cached values (the device has updated the register)
- Reorder writes (the device sees commands out of order)
- On non-x86: cause a bus error or undefined behavior

Accessor functions by width:
| Read | Write | Width |
|------|-------|-------|
| `readb()` | `writeb()` | 8-bit |
| `readw()` | `writew()` | 16-bit |
| `readl()` | `writel()` | 32-bit |
| `readq()` | `writeq()` | 64-bit |

The `ioread*`/`iowrite*` variants (`ioread32()`, `iowrite32()`, etc.) handle both MMIO and PIO (port I/O) uniformly and are preferred in portable drivers.

For MMIO with explicit memory barriers, use `readl_relaxed()`/`writel_relaxed()` plus explicit `rmb()`/`wmb()` where needed — this avoids the implicit barrier in `readl()`/`writel()` when multiple accesses are batched.

### `__rcu`

**Marks a pointer protected by RCU (Read-Copy-Update).**

```c
struct config __rcu *current_config;

/* Reader critical section */
rcu_read_lock();
struct config *cfg = rcu_dereference(current_config);
use_config(cfg);          /* cfg is stable until rcu_read_unlock */
rcu_read_unlock();

/* Updater */
struct config *new_cfg = alloc_config();
struct config *old_cfg;
spin_lock(&config_lock);
old_cfg = rcu_dereference_protected(current_config,
                                     lockdep_is_held(&config_lock));
rcu_assign_pointer(current_config, new_cfg);
spin_unlock(&config_lock);
synchronize_rcu();         /* wait for all pre-existing readers */
free_config(old_cfg);
```

`rcu_dereference()` inserts a `smp_read_barrier_depends()` (a no-op on x86 but required on DEC Alpha and for documentation purposes) and prevents the compiler from hoisting the load out of the RCU read-side critical section. Reading an `__rcu` pointer directly is a data race.

`rcu_assign_pointer(ptr, val)` ensures the pointed-to object is fully initialized before the pointer is made visible to readers (via `smp_store_release()` semantics).

### `__percpu`

**Marks a per-CPU variable or pointer.**

```c
DEFINE_PER_CPU(struct my_stats, cpu_stats);
struct my_stats __percpu *dyn_stats = alloc_percpu(struct my_stats);

/* Fast path — this_cpu operations are single-instruction on x86 */
this_cpu_inc(cpu_stats.packets);
this_cpu_add(cpu_stats.bytes, len);

/* Reading own CPU's copy (disables preemption) */
struct my_stats *s = get_cpu_ptr(dyn_stats);
s->errors++;
put_cpu_ptr(dyn_stats);

/* Accessing another CPU's copy */
struct my_stats *s = per_cpu_ptr(dyn_stats, cpu);
```

Per-CPU variables eliminate cache line bouncing on multicore systems. The `this_cpu_*` accessors are implemented as single non-atomic read-modify-write instructions on x86 (using segment prefix `%gs`), which are safe because preemption is disabled implicitly — no other task can run on this CPU during the instruction.

`alloc_percpu(type)` / `free_percpu(ptr)` for dynamically allocated per-CPU data.

---

## Function/Return Value Annotations

### `__must_check`

**The caller must not silently discard the return value.**

```c
int __must_check mutex_lock_interruptible(struct mutex *lock);
void __iomem * __must_check ioremap(resource_size_t offset, unsigned long size);
```

GCC warns (with `-Wunused-result`, enabled in the kernel Makefile) if the return value is discarded. Sparse also checks this. Common on:
- Functions returning error codes
- Allocation functions (discarding the return means ignoring allocation failure)
- Lock acquisition functions that can fail

If you genuinely intend to ignore the return value, cast to `void`:
```c
(void)do_something_optional();
```
But be honest: if the function is `__must_check`, there is usually a reason.

---

## Compiler Hint Annotations

### `__cold`

**Marks a function as rarely executed.**

```c
static void __cold report_fatal_error(const char *msg)
{
    pr_crit("Fatal: %s\n", msg);
    dump_stack();
}
```

Effects:
- The compiler places the function in the `.text.cold` ELF section, reducing I-cache pressure on the hot path
- GCC optimizes for code size rather than speed (fewer inline expansions, etc.)
- Branches targeting `__cold` functions are implicitly predicted not-taken, equivalent to wrapping the call in `unlikely()`
- Functions are also excluded from common inlining heuristics

Combine with `__noreturn` for fatal error handlers.

### `__init` / `__exit`

**Marks initialization or cleanup code that is freed after use.**

```c
static int __init my_driver_init(void)
{
    return platform_driver_register(&my_driver);
}

static void __exit my_driver_exit(void)
{
    platform_driver_unregister(&my_driver);
}

module_init(my_driver_init);
module_exit(my_driver_exit);
```

For built-in kernel code, `__init` functions and data are placed in the `.init.text` section and freed after `start_kernel()` completes (freeing several hundred KB on typical builds). Calling an `__init` function after init is complete will fault. For modules, `__exit` code is freed after the module is removed.

### `__initdata`

**Marks data only needed during initialization.**

```c
static const char __initdata my_banner[] = "MyDriver v1.0 loaded";
static struct platform_device __initdata my_pdev = { ... };
```

Placed in `.init.data` and freed along with `__init` code.

---

## Inlining Annotations

### `noinline`

**Prevents the compiler from inlining this function.**

```c
static noinline void complex_error_handler(int code)
{ ... }
```

Useful for:
- Functions you want to appear in stack traces with their own frame
- Keeping rarely-used code out of hot paths
- Preventing code size explosion from inlining large functions at many call sites

### `__always_inline`

**Forces inlining regardless of compiler heuristics or optimization level.**

```c
static __always_inline u32 read_reg(struct dev *d, unsigned int offset)
{
    return readl(d->base + offset);
}
```

Use for performance-critical accessors that must have zero call overhead. The compiler will inline even with `-O0` (though this is rarely tested). Overuse leads to code bloat.

---

## Struct Layout Annotations

### `__packed`

**Eliminates padding from a struct.**

```c
struct __packed wire_header {
    u8  version;
    u16 length;     /* unaligned: sits at offset 1, not 2 */
    u32 sequence;   /* unaligned: sits at offset 3, not 4 */
};
```

Used for network/disk on-wire formats that must match an external layout. The tradeoff: on architectures that require aligned access (ARM, MIPS, older PowerPC), accessing fields larger than 1 byte generates extra load/shift/or instructions or may trap. On x86, unaligned accesses work but are slower.

Prefer to use `le16_to_cpu()`/`be32_to_cpu()` etc. when reading fields from packed structs to handle both alignment and endianness.

### `__aligned(n)`

**Sets the alignment requirement of a struct or variable to `n` bytes.**

```c
struct cache_line {
    atomic_t count;
    char __aligned(64) padding[0];   /* force next field to new cache line */
};

DEFINE_PER_CPU_ALIGNED(struct irq_stat, irq_stat);  /* cache-line aligned */
```

Common alignments: 4, 8, 16 (SIMD), 64 (cache line). Reduces false sharing when the struct is accessed by multiple CPUs.

---

## Running Sparse

```sh
# Check a single module (only files that need recompilation)
make C=1 M=drivers/net/ethernet/intel/e1000e/

# Check all files in a module regardless of timestamps
make C=2 M=drivers/net/ethernet/intel/e1000e/

# Check a single file
make C=1 drivers/net/ethernet/intel/e1000e/netdev.o

# Check with a specific architecture
make ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- C=1 M=drivers/gpio/

# Show sparse version
sparse --version
```

Sparse output format: `file.c:line:col: warning: message`. Common warnings:
- `incorrect type in assignment (different address spaces)` — address space mismatch
- `context imbalance` — RCU/lock context not balanced
- `symbol was not declared` — missing prototype
- `cast from restricted` — unsafe cast away from `__user`/`__iomem`/`__rcu`
