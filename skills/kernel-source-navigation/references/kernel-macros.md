# Kernel Macros Reference

This document covers the most important macros in the Linux kernel, with explanations of how they work and when to use them. These are defined primarily in `include/linux/kernel.h`, `include/linux/compiler.h`, `include/linux/bug.h`, and `include/linux/math.h`.

---

## Struct Navigation

### `container_of(ptr, type, member)`

**Get the enclosing struct from a pointer to one of its members.**

```c
struct list_head {
    struct list_head *next, *prev;
};

struct task_struct {
    /* ... many fields ... */
    struct list_head tasks;   /* embedded list node */
    pid_t pid;
    /* ... */
};

/* Given a pointer to the tasks member, recover the task_struct */
struct list_head *node = get_some_list_node();
struct task_struct *task = container_of(node, struct task_struct, tasks);
```

**How it works:**

```c
#define container_of(ptr, type, member) ({                      \
    void *__mptr = (void *)(ptr);                               \
    BUILD_BUG_ON_MSG(!__same_type(*(ptr), ((type *)0)->member)  \
                     && !__same_type(*(ptr), void),             \
                     "pointer type mismatch in container_of()"); \
    ((type *)(__mptr - offsetof(type, member))); })
```

It subtracts the byte offset of `member` within `type` from the member pointer, yielding the address of the containing struct. The `BUILD_BUG_ON` ensures the pointer type matches the member type, catching errors at compile time.

This pattern is **fundamental** to the kernel's generic data structure design: `list_head`, `hlist_node`, `rb_node`, `work_struct`, etc. are all embedded in other structs and recovered via `container_of`.

### `offsetof(type, member)`

**Byte offset of a field within a struct.**

```c
size_t off = offsetof(struct inode, i_mapping);  /* e.g., 128 */
```

Standard C (defined in `<stddef.h>`, also available in kernel). Used internally by `container_of`. Useful for ABI documentation and for struct layout verification:

```c
BUILD_BUG_ON(offsetof(struct bpf_attr, prog_type) != 0);
```

---

## Array and Size Utilities

### `ARRAY_SIZE(arr)`

**Number of elements in a statically-allocated array.**

```c
static const char *names[] = { "foo", "bar", "baz" };
for (int i = 0; i < ARRAY_SIZE(names); i++)
    pr_info("%s\n", names[i]);
```

```c
#define ARRAY_SIZE(arr) (sizeof(arr) / sizeof((arr)[0]) + \
    __must_be_array(arr))
```

The `__must_be_array()` part adds a compile-time check that rejects pointer arguments (a pointer has the same result from `sizeof(ptr)/sizeof(ptr[0])` as a single-element array, which is almost never the intent). Never use `ARRAY_SIZE` on a function parameter array (it decays to a pointer).

---

## Compile-Time Assertions

### `BUILD_BUG_ON(condition)`

**Fail compilation if `condition` is true at compile time.**

```c
BUILD_BUG_ON(sizeof(struct ethhdr) != 14);
BUILD_BUG_ON(PAGE_SIZE < 4096);
BUILD_BUG_ON(NR_SYSCALLS > 512);
```

Implemented as an attempt to create a zero-length bit-field when `condition` is true, which the compiler rejects. Zero runtime overhead. Indispensable for:
- Verifying on-wire struct sizes
- Checking that an enum/array stays in sync
- Asserting architecture constants have expected values

### `BUILD_BUG_ON_ZERO(condition)`

**Like `BUILD_BUG_ON`, but usable inside expressions.** Evaluates to `0` when the condition is false (allowing it in contexts like `sizeof` expressions in macros). Causes a compile error when the condition is true.

```c
/* Used inside ARRAY_SIZE */
#define __must_be_array(a) BUILD_BUG_ON_ZERO(__same_type((a), &(a)[0]))
```

---

## Runtime Assertions and Panics

### `WARN_ON(condition)` / `WARN_ON_ONCE(condition)`

**Print a stack trace if the condition is true, then continue.**

```c
if (WARN_ON(atomic_read(&obj->refcount) < 0)) {
    /* condition was true: refcount underflow */
    return -EINVAL;
}

WARN_ON_ONCE(irqs_disabled());  /* warn only the first time this fires */
```

`WARN_ON` expands to a `unlikely()` check; when the condition is true it calls `__warn()` which:
1. Prints `WARNING:` with the source location
2. Dumps the current stack trace
3. Optionally dumps register state
4. Sets the kernel taint flag (`TAINT_WARN`)
5. **Returns to the caller** — execution continues

`WARN_ON_ONCE()` suppresses subsequent warnings from the same site using a static bool, avoiding log spam. `WARN()` and `WARN_ONCE()` take a format string:

```c
WARN(len > PAGE_SIZE, "oversized read: %zu bytes\n", len);
```

### `BUG_ON(condition)` / `BUG()`

**Trigger a kernel panic if the condition is true.**

```c
BUG_ON(irq >= nr_irqs);   /* must never happen */
if (impossible_case)
    BUG();                 /* unconditional panic */
```

`BUG()` calls `panic()` (or the architecture-specific equivalent: on x86 it executes `ud2` — an undefined instruction — to generate a clean trap). The system halts (or reboots, depending on `kernel.panic` sysctl) and dumps state.

**Guidelines:**
- Prefer `WARN_ON()` + graceful error return for conditions that are bugs but where the system might recover
- Reserve `BUG_ON()` for invariants whose violation makes continued execution dangerous (e.g., memory allocator internal consistency)
- In security-critical paths, `BUG_ON()` may be preferable to returning potentially exploitable data
- Many uses of `BUG_ON` in the kernel are candidates for replacement with `WARN_ON` + error return

---

## Branch Prediction

### `likely(x)` / `unlikely(x)`

**Hint to the compiler about which branch is expected.**

```c
/* Error check: almost never taken */
if (unlikely(err))
    return err;

/* Normal case: almost always valid */
if (likely(skb->len >= sizeof(struct ethhdr)))
    process_packet(skb);
```

Expands to `__builtin_expect(!!(x), 1)` and `__builtin_expect(!!(x), 0)` respectively. The compiler uses this to:
1. Arrange code so the predicted path has no jumps (better I-cache usage)
2. Inform the CPU's static branch predictor (relevant before the branch history is warm)

**Usage rules:**
- Use `unlikely()` around error checks and exceptional conditions
- Use `likely()` when one branch is taken >90% of the time in practice
- **Do not guess** — misplaced hints cause real performance regressions. Use `perf stat -e branch-misses` or careful profiling to confirm.
- Never use on security-critical checks (an attacker exploiting Spectre-style vulnerabilities may use prediction state)

---

## Lockless Shared Variable Access

### `READ_ONCE(x)` / `WRITE_ONCE(x, val)`

**Prevent the compiler from optimizing shared-variable accesses.**

The C memory model allows the compiler to assume that variables not modified by the current thread do not change between accesses. For variables shared between CPUs or between kernel and hardware, this assumption is invalid.

**Problem without `READ_ONCE`:**
```c
/* Compiler may hoist the read out of the loop: while (1) { if (!cached) break; } */
while (!done)
    cpu_relax();

/* Fix: */
while (!READ_ONCE(done))
    cpu_relax();
```

**Problem without `WRITE_ONCE` on 32-bit systems:**
```c
/* On 32-bit, a 64-bit write may be compiled as two 32-bit stores.
 * Another CPU could read the pointer after the first store, seeing a
 * torn half-written pointer. */
global_ptr = new_ptr;

/* Fix: */
WRITE_ONCE(global_ptr, new_ptr);
```

`READ_ONCE(x)` is implemented by casting to `volatile` for a single access, then casting back. It prevents:
- Load elimination (reading the variable only once and caching in a register)
- Load duplication (reading the variable twice for a single C expression)
- Speculative loads ahead of conditionals that guard the access

`WRITE_ONCE(x, val)` prevents:
- Store splitting (one 64-bit store becoming two 32-bit stores)
- Store elimination (compiler deciding the write is dead)
- Store reordering relative to other `WRITE_ONCE` accesses (within compiler ordering constraints)

**`READ_ONCE`/`WRITE_ONCE` do NOT provide CPU memory ordering** — they only constrain the compiler. For ordering between CPUs, use `smp_load_acquire()` / `smp_store_release()` or explicit `smp_rmb()` / `smp_wmb()` / `smp_mb()` barriers.

---

## Error Pointer Encoding

### `IS_ERR(ptr)` / `PTR_ERR(ptr)` / `ERR_PTR(errno)` / `IS_ERR_OR_NULL(ptr)`

**Encode error codes as pointers to avoid extra out-parameters.**

The kernel reserves the final 4 KB of the virtual address space (`MAX_ERRNO = 4095`, addresses from `-4095` cast to pointer through the end of the address space) for error codes. This range is never a valid kernel pointer.

```c
/* A function returning a pointer or an error */
struct dentry *lookup_dentry(const char *name)
{
    struct dentry *d = find_in_cache(name);
    if (d)
        return d;

    d = alloc_dentry(name);
    if (!d)
        return ERR_PTR(-ENOMEM);

    int err = populate_dentry(d);
    if (err) {
        free_dentry(d);
        return ERR_PTR(err);
    }

    return d;
}

/* Caller */
struct dentry *d = lookup_dentry("foo");
if (IS_ERR(d)) {
    int err = PTR_ERR(d);
    pr_err("lookup failed: %d\n", err);
    return err;
}
use_dentry(d);
```

Implementation:
```c
#define MAX_ERRNO   4095

static inline bool IS_ERR(const void *ptr)
{
    return (unsigned long)ptr >= (unsigned long)-MAX_ERRNO;
}

static inline long PTR_ERR(const void *ptr)
{
    return (long)ptr;
}

static inline void *ERR_PTR(long error)
{
    return (void *)error;
}

static inline bool IS_ERR_OR_NULL(const void *ptr)
{
    return !ptr || IS_ERR(ptr);
}
```

`IS_ERR_OR_NULL` handles the case where `NULL` is also an error indicator (some older APIs). Prefer functions that consistently return either a valid pointer or `ERR_PTR(errno)` without using `NULL` as an error.

**Common mistake:** forgetting to call `IS_ERR()` before using the pointer, or calling `PTR_ERR()` on a non-error pointer. Always check `IS_ERR()` immediately after a function that may return an error pointer.

---

## Type-Safe Arithmetic

### `min(a, b)` / `max(a, b)` / `clamp(val, lo, hi)`

```c
size_t to_copy = min(user_len, PAGE_SIZE);
int clamped = clamp(raw_value, INT_MIN / 2, INT_MAX / 2);
```

The kernel's `min`/`max` macros use a GCC extension to evaluate arguments exactly once and to **warn if the types differ**:

```c
#define min(x, y) ({                            \
    typeof(x) _min1 = (x);                      \
    typeof(y) _min2 = (y);                      \
    (void)(&_min1 == &_min2);  /* type check */ \
    _min1 < _min2 ? _min1 : _min2; })
```

The `(void)(&_min1 == &_min2)` line compares pointers of the types, generating a compiler warning if `typeof(x) != typeof(y)`. This catches signed/unsigned comparison bugs.

### `min_t(type, a, b)` / `max_t(type, a, b)`

**Explicit type versions** — cast both arguments to `type` before comparison:

```c
/* When a and b have different but compatible types */
size_t result = min_t(size_t, count, INT_MAX);
```

### `clamp_t(type, val, lo, hi)`

```c
int prio = clamp_t(int, raw_prio, MIN_NICE, MAX_NICE);
```

### `swap(a, b)`

**Swap two variables of the same type:**

```c
swap(list->prev, list->next);
swap(a, b);
```

Uses `typeof()` to work on any type without a temporary variable declaration at the call site.

---

## Alignment and Division

### `DIV_ROUND_UP(n, d)`

**Integer division rounding up:**

```c
#define DIV_ROUND_UP(n, d) (((n) + (d) - 1) / (d))

int pages = DIV_ROUND_UP(byte_count, PAGE_SIZE);
int blocks = DIV_ROUND_UP(len, BLOCK_SIZE);
```

### `ALIGN(x, a)` / `ALIGN_DOWN(x, a)` / `IS_ALIGNED(x, a)`

**Round up/down to an alignment boundary (must be a power of two):**

```c
unsigned long aligned = ALIGN(addr, 64);        /* round up to 64-byte boundary */
unsigned long down    = ALIGN_DOWN(addr, PAGE_SIZE);
bool ok = IS_ALIGNED(addr, sizeof(u64));         /* check 8-byte alignment */
```

```c
#define ALIGN(x, a)         __ALIGN_KERNEL((x), (a))
#define __ALIGN_KERNEL(x, a) __ALIGN_KERNEL_MASK(x, (typeof(x))(a) - 1)
#define __ALIGN_KERNEL_MASK(x, mask) (((x) + (mask)) & ~(mask))
```

`ALIGN` is only correct for power-of-two alignments. For arbitrary alignment, use `DIV_ROUND_UP(x, a) * a`.

### `round_up(x, y)` / `round_down(x, y)`

Same as `ALIGN`/`ALIGN_DOWN` but available in some contexts with different naming conventions. Works on any type.

---

## String and Token Utilities

### `__stringify(x)`

**Convert a preprocessor token to a string literal:**

```c
#define DRIVER_VERSION 3.14
MODULE_VERSION(__stringify(DRIVER_VERSION));  /* "3.14" */

/* Common in syscall tables */
#define SYSCALL_DEFINE0(name) \
    asmlinkage long sys_##name(void); \
    SYSCALL_METADATA(__stringify(name), ...)
```

Two-level stringify is needed to expand macros before stringification:
```c
#define __stringify_1(x) #x
#define __stringify(x)   __stringify_1(x)
```

---

## One-Time Initialization

### `DO_ONCE(func, ...)` / Static Local Pattern

For initialization that must happen exactly once (not necessarily at module load):

```c
/* C11 / kernel approach: static local with guard */
static int __init_once setup_done;

if (!READ_ONCE(setup_done)) {
    /* ... */
    WRITE_ONCE(setup_done, 1);
}

/* Better: use DO_ONCE for guaranteed single execution */
static void init_lookup_table(void)
{
    /* populate table */
}

DO_ONCE(init_lookup_table);
```

`DO_ONCE()` (defined in `include/linux/once.h`) uses a static bool and `try_module_get()`/module infrastructure to ensure the function runs exactly once, even under concurrent callers.
