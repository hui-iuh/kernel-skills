# Kernel Internals Skill

## When This Skill Applies

Load this skill when the conversation involves:
- Linux kernel data structures (`task_struct`, `mm_struct`, `inode`, etc.)
- Memory allocation in the kernel (`kmalloc`, `vmalloc`, GFP flags)
- Kernel locking primitives (spinlock, mutex, RCU, rwlock)
- Interrupt context, softirqs, workqueues
- Process/thread identity in the kernel
- Kernel scheduling, CFS, preemption
- VFS, networking, or other subsystem internals
- Writing or reviewing kernel module code

## Version Notes — CRITICAL

**Always confirm the kernel version before giving API-specific advice.**

Default: assume **LTS kernels** (5.15, 6.1, 6.6) when not specified.

Critical API changes — see `references/version-compat.md` for the full table:
- `task_struct->state` → `task_struct->__state` (5.14)
- `set_task_state()` → `WRITE_ONCE(t->__state, s)` (5.14)
- `mmap_sem` → `mmap_lock` (5.8)
- `get_user_pages` signature changed (5.9)
- `timer_setup()` replaced `init_timer()` (4.15)
- Page → folio migration ongoing (5.16+)

---

## Kernel Integer Type Aliases

The kernel defines its own integer types. Use these in kernel code, not `<stdint.h>` types:

| Kernel type | C equivalent | Use when |
|---|---|---|
| `u8`, `u16`, `u32`, `u64` | `uint8_t`, etc. | General kernel code |
| `s8`, `s16`, `s32`, `s64` | `int8_t`, etc. | Signed kernel types |
| `__u8`, `__u16`, `__u32`, `__u64` | `uint8_t`, etc. | UAPI headers (user-visible ABI) |
| `__be16`, `__be32`, `__be64` | big-endian, annotated with sparse | Network byte order |
| `__le16`, `__le32`, `__le64` | little-endian, annotated | Little-endian values |

**Do not use** `uint32_t`, `int64_t` etc. in kernel code. Use `u32`, `s64` etc.

---

## PID vs TID: The Critical Gotcha

```c
struct task_struct *t = current;

// This is WRONG if you mean "process ID":
pid_t pid = t->pid;   // This is actually the THREAD ID

// POSIX PID (what getpid() returns, shared by all threads):
pid_t tgid = t->tgid;  // This is the POSIX PID

// The naming confusion: Linux internally calls it tgid (thread group ID)
// but userspace sees it as the PID
```

**Rule:** In the kernel, when you want the POSIX PID (what a user sees as the process ID), use `task->tgid`. `task->pid` is the per-thread ID.

---

## `container_of()` — The Core Idiom

Kernel data structures embed data rather than using pointers. `container_of` recovers the outer struct from a pointer to an embedded member:

```c
// Given a pointer to the embedded list_head, get the enclosing struct
struct list_head *pos;
list_for_each(pos, &my_list) {
    struct my_struct *s = container_of(pos, struct my_struct, list_node);
    // s is now the enclosing struct
    do_something(s->data);
}
```

**Implementation (simplified):**
```c
#define container_of(ptr, type, member) ({             \
    const typeof(((type *)0)->member) *__mptr = (ptr); \
    (type *)((char *)__mptr - offsetof(type, member)); \
})
```

Safe because: `offsetof` gives the member's compile-time offset; pointer arithmetic from `char *` gives the base address. The `typeof` check ensures type safety.

---

## Embedded Linked Lists

The kernel uses embedded `list_head` instead of pointers-to-nodes:

```c
// Embedding in a struct
struct my_device {
    int id;
    char name[32];
    struct list_head list;  // embedded, not a pointer
};

// Declaration
LIST_HEAD(device_list);  // global list head

// Adding
struct my_device *dev = kmalloc(sizeof(*dev), GFP_KERNEL);
INIT_LIST_HEAD(&dev->list);
list_add_tail(&dev->list, &device_list);

// Iterating (safe: uses container_of internally)
struct my_device *dev;
list_for_each_entry(dev, &device_list, list) {
    printk(KERN_INFO "device: %s\n", dev->name);
}

// Safe iteration (allows deletion during loop)
struct my_device *tmp;
list_for_each_entry_safe(dev, tmp, &device_list, list) {
    if (dev->id == target_id) {
        list_del(&dev->list);
        kfree(dev);
    }
}
```

**`hlist` for hash tables:** Singly-linked for the bucket entries, doubly-linked list head. Saves memory when there are many short lists.

```c
struct hlist_head buckets[HASH_SIZE];  // array of heads

struct my_entry {
    u32 key;
    struct hlist_node node;
};

// Add: hash_add(table, &entry->node, key)
// Find: hash_for_each_possible(table, entry, node, key)
```

---

## GFP Flags Decision Tree

```
Allocating memory in kernel code?
│
├── In interrupt/softirq/spinlock-held context?
│   └── YES → GFP_ATOMIC  (cannot sleep, may fail)
│             GFP_NOWAIT  (cannot sleep, may fail, no emergency pool)
│
└── In process context (can sleep)?
    ├── Normal allocation → GFP_KERNEL  (may sleep, preferred)
    ├── Urgent/critical → GFP_KERNEL | __GFP_HIGH
    ├── No FS/IO reclaim → GFP_NOFS  (prevent deadlock in FS code)
    ├── No I/O at all → GFP_NOIO    (prevent deadlock in block code)
    └── DMA allocation → GFP_DMA    (low memory zone, old hardware)
```

**GFP_KERNEL:** Most common. Can sleep if memory is tight (triggers reclaim). Use in module init, open operations, etc.

**GFP_ATOMIC:** Zero-sleep guarantee. Uses emergency reserve. More expensive. Use only when truly in non-sleeping context.

**`__GFP_ZERO`:** Zero-initialize the memory. Equivalent to `kzalloc`.

```c
// Most common patterns:
void *buf = kmalloc(size, GFP_KERNEL);        // may sleep, raw memory
void *buf = kzalloc(size, GFP_KERNEL);        // zero-initialized
void *buf = kmalloc(size, GFP_ATOMIC);        // interrupt context

// Check if you're in atomic context:
if (in_atomic() || in_interrupt())
    flags = GFP_ATOMIC;
else
    flags = GFP_KERNEL;
```

---

## kmalloc vs vmalloc vs Slab Caches

| Allocator | When to use | Limits | Contiguous? |
|---|---|---|---|
| `kmalloc(size, flags)` | Small allocations, DMA | ~128KB practical limit | Physically contiguous |
| `kzalloc(size, flags)` | Same + zeroed | Same | Same |
| `vmalloc(size)` | Large allocations | Limited by virtual address space | Virtually contiguous only |
| `kmem_cache_alloc(cache, flags)` | Many same-size objects | Unlimited | Physically contiguous |

**`kmalloc` limits:** In practice, avoid allocations > 32KB. The kernel uses order-based allocation; large orders may fail even with `GFP_KERNEL`.

**`vmalloc`:** Cannot be used for DMA. Cannot be used in interrupt context. Slower (page table setup). Use for large buffers where physical contiguity is not required.

**Slab caches:** For high-frequency same-size allocations (sockets, dentries, inodes):
```c
// Create a slab cache
static struct kmem_cache *my_cache;
my_cache = kmem_cache_create("my_cache", sizeof(struct my_obj), 0,
                              SLAB_HWCACHE_ALIGN, NULL);

// Allocate from cache
struct my_obj *obj = kmem_cache_alloc(my_cache, GFP_KERNEL);

// Free back to cache
kmem_cache_free(my_cache, obj);

// Destroy cache (in module exit)
kmem_cache_destroy(my_cache);
```

---

## `preempt_count` Encoding

`preempt_count` is a single per-CPU integer encoding multiple context levels:

```
Bits 0-7:    preemption counter (PREEMPT_MASK)
Bits 8-15:   softirq counter (SOFTIRQ_MASK)
Bits 16-19:  hardirq counter (HARDIRQ_MASK)
Bit 20:      NMI flag (NMI_MASK)
```

Key macros to query context:
```c
in_task()         // running in process context (not interrupt)
in_interrupt()    // in any interrupt context (hard/soft/NMI)
in_hardirq()      // in hardware interrupt handler
in_softirq()      // in softirq or tasklet
in_nmi()          // in NMI handler
in_atomic()       // in any non-sleeping context (includes spinlocks)
preemptible()     // can call schedule()
```

**Sleeping in atomic context** causes the kernel to either panic (with `CONFIG_DEBUG_ATOMIC_SLEEP`) or silently corrupt state. Always check context before using `GFP_KERNEL` or holding a mutex.

---

## RCU Quick Model

RCU (Read-Copy-Update) is the kernel's most scalable read-mostly synchronization mechanism.

**Core rule:** Readers hold an RCU read-side lock (cheap, no contention). Writers make a new version and wait for all current readers to finish before freeing the old version.

```c
// READER: must not sleep inside rcu_read_lock/unlock
rcu_read_lock();
struct my_data *p = rcu_dereference(global_ptr);  // safe atomic read
if (p)
    use_data(p->value);  // valid while RCU read lock held
rcu_read_unlock();

// WRITER: update and synchronize
struct my_data *old_p;
struct my_data *new_p = kmalloc(sizeof(*new_p), GFP_KERNEL);
new_p->value = new_value;

spin_lock(&my_lock);  // protect against concurrent writers
old_p = rcu_dereference_protected(global_ptr, lockdep_is_held(&my_lock));
rcu_assign_pointer(global_ptr, new_p);  // safe atomic write
spin_unlock(&my_lock);

// Wait for all in-progress readers to finish (may sleep)
synchronize_rcu();
kfree(old_p);  // safe: no reader holds a reference to old_p
```

**`call_rcu`** (non-sleeping alternative to `synchronize_rcu`):
```c
// Schedule free for after grace period
void my_free_callback(struct rcu_head *head) {
    struct my_data *p = container_of(head, struct my_data, rcu_head);
    kfree(p);
}
call_rcu(&old_p->rcu_head, my_free_callback);
```

See `references/rcu.md` for full RCU tutorial.

---

## Locking Summary

| Lock | Context | Sleeping | Use case |
|---|---|---|---|
| `spinlock_t` | Any | No | Short critical sections, IRQ-safe variant available |
| `raw_spinlock_t` | Any | No | RT-kernel safe spinlock |
| `mutex` | Process | Yes | Longer critical sections, can sleep |
| `rw_semaphore` | Process | Yes | Multiple readers, one writer |
| `rwlock_t` | Any | No | Read-heavy spinlock |
| RCU | Any (readers) | Yes (writers, synchronize_rcu) | Read-mostly, very fast readers |
| `seqlock_t` | Any | No | High-frequency updates, retry on reader |

**Locking rules:**
1. Never sleep while holding a spinlock
2. Always acquire locks in a consistent order to prevent deadlock
3. Use `spin_lock_irqsave()` if the lock might be acquired from an IRQ handler
4. Use lockdep annotations to verify correct usage at runtime

---

## Reference Files

- `references/memory-management.md` — Page allocator, slab, vmalloc, reclaim
- `references/scheduler.md` — CFS internals, task states, scheduling classes
- `references/vfs.md` — VFS objects: super_block, inode, dentry, file
- `references/networking.md` — sk_buff, socket, TCP receive path
- `references/locking.md` — All locking primitives, lockdep, deadlock prevention
- `references/rcu.md` — Full RCU tutorial: readers, writers, grace periods, SRCU
- `references/version-compat.md` — API compatibility table by kernel version
