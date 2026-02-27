# Kernel Locking — Complete Reference

## The Fundamental Rule

**Never sleep while holding a spinlock.** This includes: calling `kmalloc(GFP_KERNEL)`, using mutexes, calling `schedule()`, or accessing user memory.

---

## Spinlocks (`spinlock_t`)

For short critical sections that must work in interrupt context.

```c
#include <linux/spinlock.h>

spinlock_t my_lock;
spin_lock_init(&my_lock);  // dynamic init
// or: DEFINE_SPINLOCK(my_lock);  // static init

// Basic usage (process context only)
spin_lock(&my_lock);
/* critical section — cannot sleep */
spin_unlock(&my_lock);

// IRQ-safe: disables interrupts on local CPU
unsigned long flags;
spin_lock_irqsave(&my_lock, flags);
/* safe against IRQ handlers on this CPU */
spin_unlock_irqrestore(&my_lock, flags);

// If you know IRQs are already disabled:
spin_lock_irq(&my_lock);
spin_unlock_irq(&my_lock);

// BH-safe: disables softirqs (bottom halves)
spin_lock_bh(&my_lock);
spin_unlock_bh(&my_lock);

// Non-sleeping trylock (returns 1 on success, 0 on failure)
if (spin_trylock(&my_lock)) {
    /* got the lock */
    spin_unlock(&my_lock);
}
```

**When to use `irqsave` vs plain:** If the lock is ever acquired from an interrupt handler, ALL acquisitions must use `irqsave`. Otherwise, if an IRQ fires while holding the plain lock, the IRQ handler will try to acquire the lock → deadlock.

---

## Mutexes (`struct mutex`)

For process-context critical sections that may sleep.

```c
#include <linux/mutex.h>

struct mutex my_mutex;
mutex_init(&my_mutex);
// or: DEFINE_MUTEX(my_mutex);

// Acquire (may sleep, interruptible or not)
mutex_lock(&my_mutex);           // sleep until acquired
mutex_lock_interruptible(&my_mutex);  // returns -EINTR if signal received
mutex_lock_killable(&my_mutex);  // returns -EINTR only for fatal signals

// Release
mutex_unlock(&my_mutex);

// Non-sleeping trylock
if (mutex_trylock(&my_mutex)) {
    /* got the lock */
    mutex_unlock(&my_mutex);
}
```

**Mutex constraints:**
- Cannot be used in interrupt context
- Cannot be used in atomic context (spinlock held, etc.)
- Must be unlocked by the same task that locked it
- Not recursive (locking twice deadlocks)

---

## Read-Write Semaphores (`struct rw_semaphore`)

Multiple concurrent readers, one exclusive writer.

```c
#include <linux/rwsem.h>

struct rw_semaphore my_rwsem;
init_rwsem(&my_rwsem);

// Reader side (multiple concurrent readers allowed)
down_read(&my_rwsem);
/* read the shared data */
up_read(&my_rwsem);

// Writer side (exclusive)
down_write(&my_rwsem);
/* modify the shared data */
up_write(&my_rwsem);

// Try variants (non-blocking)
if (down_read_trylock(&my_rwsem)) { ... up_read(&my_rwsem); }
if (down_write_trylock(&my_rwsem)) { ... up_write(&my_rwsem); }

// Downgrade writer to reader (without releasing)
downgrade_write(&my_rwsem);  // convert exclusive → shared
```

**`mmap_lock` is an `rw_semaphore`** (formerly `mmap_sem`):
```c
// Kernel 5.8+ API:
mmap_read_lock(mm);
mmap_read_unlock(mm);
mmap_write_lock(mm);
mmap_write_unlock(mm);
```

---

## Read-Write Spinlocks (`rwlock_t`)

Like rwsem but non-sleeping (for interrupt context).

```c
rwlock_t my_rwlock = __RW_LOCK_UNLOCKED(my_rwlock);

read_lock(&my_rwlock);
/* read critical section */
read_unlock(&my_rwlock);

write_lock(&my_rwlock);
/* write critical section */
write_unlock(&my_rwlock);

// IRQ-safe variants
read_lock_irqsave(&my_rwlock, flags);
read_unlock_irqrestore(&my_rwlock, flags);
```

---

## Seqlocks (`seqlock_t`)

For very frequently updated counters read rarely. Readers retry if a write occurred.

```c
seqlock_t my_seqlock = __SEQLOCK_UNLOCKED(my_seqlock);

// Writer (exclusive)
write_seqlock(&my_seqlock);
/* update shared data */
write_sequnlock(&my_seqlock);

// Reader (may retry)
unsigned int seq;
do {
    seq = read_seqbegin(&my_seqlock);
    /* read the data */
} while (read_seqretry(&my_seqlock, seq));
```

Used in the kernel for `jiffies_64`, wall clock, and similar high-frequency counters.

---

## Atomic Operations

For single-variable updates without locks.

```c
#include <linux/atomic.h>

atomic_t counter = ATOMIC_INIT(0);

atomic_inc(&counter);                // counter++
atomic_dec(&counter);                // counter--
atomic_add(5, &counter);             // counter += 5
int val = atomic_read(&counter);     // read
atomic_set(&counter, 42);            // write

// Returns value BEFORE operation
int old = atomic_fetch_add(1, &counter);
int old = atomic_fetch_or(flag, &flags_var);

// Compare-and-swap (CAS)
int expected = 0;
int new_val = 1;
// Returns true if exchange happened (old == expected)
bool ok = atomic_cmpxchg(&counter, expected, new_val) == expected;

// 64-bit: atomic64_t
atomic64_t big_counter = ATOMIC64_INIT(0);
atomic64_inc(&big_counter);
```

---

## Per-CPU Variables

No synchronization needed — each CPU has its own copy.

```c
#include <linux/percpu.h>

DEFINE_PER_CPU(int, my_counter);

// Access from current CPU (must disable preemption)
get_cpu_var(my_counter)++;
put_cpu_var(my_counter);

// Or explicitly:
preempt_disable();
__this_cpu_add(my_counter, 1);
preempt_enable();

// From a specific CPU:
int val = per_cpu(my_counter, cpu);
```

Per-CPU variables are heavily used for performance counters in the kernel.

---

## RCU (Read-Copy-Update)

See SKILL.md quick model and `references/rcu.md` for the full tutorial.

Quick reference:
```c
rcu_read_lock();
struct data *p = rcu_dereference(global_ptr);
if (p) use(p);
rcu_read_unlock();

// Update:
new_p = allocate_and_fill();
old_p = rcu_replace_pointer(global_ptr, new_p, /* condition */);
synchronize_rcu();  // or call_rcu(&old_p->rcu_head, free_fn)
kfree(old_p);
```

---

## SRCU (Sleepable RCU)

Like RCU but readers can sleep. Needed for file system operations.

```c
#include <linux/srcu.h>

DEFINE_STATIC_SRCU(my_srcu);

// Reader (can sleep inside)
int idx = srcu_read_lock(&my_srcu);
/* can sleep here */
srcu_read_unlock(&my_srcu, idx);

// Writer
synchronize_srcu(&my_srcu);  // wait for all current readers
```

---

## Lockdep (Lock Dependency Checker)

Enable in `.config`:
```
CONFIG_PROVE_LOCKING=y
CONFIG_DEBUG_LOCK_ALLOC=y
CONFIG_LOCKDEP=y
```

Lockdep validates:
- Lock ordering is consistent (prevents deadlocks)
- Locks not held across sleeping operations
- IRQ-safe locks used correctly

When lockdep reports a violation:
```
WARNING: possible circular locking dependency detected
...
but this lock takes another lock in a different order:

lock A → lock B (seen here)
lock B → lock A (seen elsewhere)
```

**Fix:** Establish a consistent locking order and document it (e.g., "always acquire A before B").

Annotation helpers for lockdep:
```c
lockdep_assert_held(&my_lock);         // assert lock is held here
lockdep_assert_held_read(&my_rwsem);   // assert read-held
lockdep_is_held(&my_lock)              // returns 1 if held (for rcu_dereference_protected)
```

---

## Locking Anti-Patterns

### 1. Double locking (deadlock)
```c
// WRONG
mutex_lock(&a);
mutex_lock(&a);  // deadlock!
```

### 2. Wrong lock for context
```c
// WRONG — mutex in interrupt handler
irqreturn_t my_irq_handler(int irq, void *dev_id) {
    mutex_lock(&my_mutex);  // can sleep → BUG
    ...
}
```

### 3. Missing IRQ safety
```c
// WRONG — if lock is also acquired in IRQ handler
spin_lock(&my_lock);        // doesn't save IRQ state
/* IRQ fires here → deadlock */
spin_unlock(&my_lock);

// CORRECT
spin_lock_irqsave(&my_lock, flags);
spin_unlock_irqrestore(&my_lock, flags);
```

### 4. Lock ordering violation
```c
// Thread A: lock X, then Y
// Thread B: lock Y, then X
// → potential deadlock

// Fix: always acquire in same order: X then Y
```
