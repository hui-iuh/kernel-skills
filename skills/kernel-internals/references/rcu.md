# RCU (Read-Copy-Update) — Complete Tutorial

## What RCU Is

RCU is a synchronization mechanism that allows reads to proceed with no locking overhead while writes follow a "publish-subscribe" pattern. It's the kernel's most scalable lock for read-heavy workloads.

**Core insight:** Instead of synchronizing readers and writers, RCU:
1. Lets readers run without any lock or atomic operation
2. Makes writers create a new version of data
3. Has writers wait until all *current* readers finish (grace period)
4. Only then frees the old data

The reader never waits; the writer pays the cost.

---

## RCU Primitives

### Reader Side

```c
rcu_read_lock();
// Between these two calls, you are in an "RCU read-side critical section"
// - Preemption is disabled on non-PREEMPT_RCU kernels
// - You CANNOT sleep here on classic RCU (use SRCU instead)
// - Very cheap: typically compiles to a barrier or nothing

struct my_data *p = rcu_dereference(shared_ptr);
// rcu_dereference() is an annotated load — tells the compiler this is RCU-protected
// and inserts necessary memory barriers on non-x86 architectures

if (p) {
    use(p->data);  // safe: p won't be freed during read-side critical section
}
rcu_read_unlock();
// After this point, p may be freed by a waiting writer
// DO NOT access p after rcu_read_unlock()
```

**Critical constraint:** Do NOT sleep between `rcu_read_lock()` and `rcu_read_unlock()` (on non-SRCU RCU). Sleeping here would extend the grace period indefinitely.

### Writer Side — Update Pattern

```c
// Step 1: Create new data
struct my_data *new_p = kmalloc(sizeof(*new_p), GFP_KERNEL);
memcpy(new_p, old_data, sizeof(*new_p));
new_p->field = new_value;

// Step 2: Protect against concurrent writers with a lock
spin_lock(&my_write_lock);

// Step 3: Publish new version (atomic pointer store with memory barrier)
struct my_data *old_p = rcu_dereference_protected(shared_ptr,
                            lockdep_is_held(&my_write_lock));
rcu_assign_pointer(shared_ptr, new_p);
// All readers starting AFTER this point see new_p
// Readers in progress may still see old_p

spin_unlock(&my_write_lock);

// Step 4: Wait for all pre-existing readers to finish
synchronize_rcu();
// This function sleeps until a full grace period elapses
// After it returns, no reader holds a reference to old_p

// Step 5: Free old data
kfree(old_p);
```

### Asynchronous Reclaim with `call_rcu`

If you can't sleep in the writer (but `synchronize_rcu()` sleeps):

```c
struct my_data {
    int value;
    struct rcu_head rcu;  // must be embedded in the freed struct
};

// Free callback (called after grace period)
static void my_rcu_free(struct rcu_head *head)
{
    struct my_data *p = container_of(head, struct my_data, rcu);
    kfree(p);
}

// In writer:
rcu_assign_pointer(shared_ptr, new_p);
call_rcu(&old_p->rcu, my_rcu_free);
// Returns immediately; free happens asynchronously
```

---

## RCU with Lists

Most common RCU pattern: protecting a linked list.

```c
// Using list_head
LIST_HEAD(my_list);  // protected by RCU

// Reader: iterate the list safely
struct my_entry {
    int data;
    struct list_head list;
    struct rcu_head rcu;
};

// Safe RCU list iteration
rcu_read_lock();
struct my_entry *e;
list_for_each_entry_rcu(e, &my_list, list) {
    // e is valid here
    printk("data: %d\n", e->data);
}
rcu_read_unlock();

// Writer: add entry
struct my_entry *new_e = kmalloc(...);
spin_lock(&list_lock);
list_add_rcu(&new_e->list, &my_list);
spin_unlock(&list_lock);

// Writer: delete entry
spin_lock(&list_lock);
list_del_rcu(&old_e->list);  // removes from list, readers may still traverse
spin_unlock(&list_lock);

synchronize_rcu();  // wait for readers traversing the list to finish
kfree(old_e);       // now safe
// or: call_rcu(&old_e->rcu, free_fn);
```

---

## RCU Hashtables

`hlist_rcu` for RCU-protected hash tables:

```c
// Reader
rcu_read_lock();
hlist_for_each_entry_rcu(entry, head, list) {
    if (entry->key == target_key)
        found = entry;
}
rcu_read_unlock();

// Writer
hlist_add_head_rcu(&new_entry->list, head);

// Delete
hlist_del_rcu(&entry->list);
synchronize_rcu();
kfree(entry);
```

---

## `rcu_dereference` Variants

Different annotations for different contexts:

| Macro | Context | Use when |
|---|---|---|
| `rcu_dereference(p)` | RCU read-side CS | Standard reader |
| `rcu_dereference_protected(p, cond)` | Holding update-side lock | Writer updating the pointer |
| `rcu_dereference_check(p, cond)` | Either | When both contexts are valid |
| `rcu_dereference_raw(p)` | Any | Debug/trace code; skips checks |

```c
// In a writer holding a spinlock:
spin_lock(&my_lock);
struct data *p = rcu_dereference_protected(shared_ptr,
                     lockdep_is_held(&my_lock));
// Now safe to do non-RCU operations on p
spin_unlock(&my_lock);
```

---

## Grace Periods

A **grace period** is a time window after `rcu_assign_pointer()` during which all pre-existing read-side critical sections must complete.

```
Timeline:
  Time →
  readers:  [===reader A===]  [===reader B===]
  writer:   assign_ptr()  synchronize_rcu()
                          ^---- grace period ----^
                                                  ^ writer can free old data
```

`synchronize_rcu()`:
- Sleeps until a full grace period elapses
- May take milliseconds on loaded systems
- Cannot be called from interrupt context
- Called automatically by some kernel infrastructure

---

## SRCU (Sleepable RCU)

Use SRCU when readers need to sleep (e.g., in file system callbacks, user-mode helper calls).

```c
#include <linux/srcu.h>

// Static init
DEFINE_STATIC_SRCU(my_srcu);

// Dynamic init
struct srcu_struct my_srcu;
init_srcu_struct(&my_srcu);

// Reader (can call schedule(), sleep, etc.)
int idx = srcu_read_lock(&my_srcu);
/* sleeping operations allowed here */
srcu_read_unlock(&my_srcu, idx);

// Writer
old_p = rcu_dereference_check(ptr, ...);
rcu_assign_pointer(ptr, new_p);
synchronize_srcu(&my_srcu);  // may be slow if readers are sleeping
kfree(old_p);

// Cleanup
cleanup_srcu_struct(&my_srcu);
```

SRCU costs more than regular RCU (per-SRCU state tracking). Use only when you genuinely need sleepable readers.

---

## Quiescent State and RCU Contexts

A **quiescent state** is a point where a CPU is not in an RCU read-side critical section:
- Userspace execution
- `schedule()` call
- Idle loop
- CPU offline

The kernel's RCU machinery detects quiescent states to advance grace periods.

**Implications:**
- On fully preemptible kernels (`CONFIG_PREEMPT_RCU`), preemption can happen inside `rcu_read_lock()`. The task is tracked and must check in before freeing is allowed.
- On classic kernels, `rcu_read_lock()` disables preemption, making the critical section atomic.

---

## Common RCU Mistakes

### 1. Sleeping in RCU read-side critical section (non-SRCU)
```c
rcu_read_lock();
msleep(100);  // BUG: extends grace period indefinitely
rcu_read_unlock();
```

### 2. Using data after `rcu_read_unlock()`
```c
rcu_read_lock();
struct data *p = rcu_dereference(shared_ptr);
rcu_read_unlock();
use(p->field);  // BUG: p may have been freed
```

### 3. Forgetting to synchronize before freeing
```c
rcu_assign_pointer(shared_ptr, new_p);
kfree(old_p);  // BUG: readers may still hold old_p
// MUST call synchronize_rcu() first
```

### 4. Direct pointer read without `rcu_dereference()`
```c
rcu_read_lock();
struct data *p = shared_ptr;  // WRONG: missing memory barrier
rcu_read_unlock();
```

### 5. Writing without update-side lock
```c
// Two concurrent writers without a lock:
// Thread A: rcu_assign_pointer(ptr, A);
// Thread B: rcu_assign_pointer(ptr, B);
// One assignment lost!
// Always protect writers with a spinlock or mutex
```

---

## Debugging RCU

```bash
# Enable RCU debugging
CONFIG_RCU_EXPERT=y
CONFIG_RCU_TRACE=y
CONFIG_RCU_BOOST=y  # for PREEMPT_RCU

# Check RCU grace period stats
cat /sys/kernel/debug/rcu/rcu_preempt/rcudata

# Check for RCU stalls (in dmesg)
# "INFO: rcu_sched self-detected stall on CPU..."
# Usually means a task is stuck in a read-side critical section

# bpftrace one-liner to trace long RCU critical sections
bpftrace -e 'k:rcu_read_lock { @ts[tid] = nsecs; }
             k:rcu_read_unlock / @ts[tid] / {
               @latency = hist(nsecs - @ts[tid]);
               delete(@ts[tid]);
             }'
```
