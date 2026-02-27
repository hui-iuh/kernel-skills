# Kernel Linked List Patterns

The Linux kernel provides several linked list implementations, each optimized for different use cases. All are defined in `include/linux/list.h`, `include/linux/llist.h`, and `include/linux/rculist.h`. Understanding which to use — and the pitfalls of each — is essential for writing correct kernel code.

---

## The Embedded List Design

The kernel's linked lists do **not** store pointers to data. Instead, the list node (`struct list_head`) is embedded directly inside the data structure. This design has two major advantages:

1. **No separate allocation**: The list node is part of the object. No extra `kmalloc` for a wrapper node, no extra `kfree`, no double-pointer indirection.
2. **Cache efficiency**: Traversing the list accesses the embedded objects directly. With a pointer-based list, each hop would require a separate memory access to reach the data.

The tradeoff is that `container_of()` is needed to recover the enclosing struct:

```
 struct task_struct           struct task_struct
 +------------------+         +------------------+
 | pid              |         | pid              |
 | ...              |         | ...              |
 | tasks.next  -------->      | tasks.next  -------->  ...
 | tasks.prev  <--------      | tasks.prev  <--------
 | ...              |         | ...              |
 +------------------+         +------------------+
        ^                            ^
        |                            |
   container_of()              container_of()
   from list.next              from list.next
```

---

## `list_head` — Doubly-Linked Circular List

The foundational list type. Circular: the last element's `next` points to the head, and the head's `prev` points to the last element. The head itself is typically not a data node but a sentinel.

```c
struct list_head {
    struct list_head *next, *prev;
};
```

### Initialization

```c
/* Static initialization */
static LIST_HEAD(my_list);        /* declare and initialize a list head */

/* Initialize a list embedded in a struct */
struct my_obj {
    int data;
    struct list_head node;
};

struct my_obj obj;
INIT_LIST_HEAD(&obj.node);        /* node.next = node.prev = &obj.node */
```

An initialized empty list head points to itself. This is what makes `list_empty()` work:

```c
static inline int list_empty(const struct list_head *head)
{
    return READ_ONCE(head->next) == head;
}
```

### Adding Elements

```c
list_add(&new_node, &head);       /* insert at head (LIFO / stack behavior) */
list_add_tail(&new_node, &head);  /* insert at tail (FIFO / queue behavior) */
```

Both are O(1). Internally, `list_add` links the new node between `head` and `head->next`.

### Removing Elements

```c
list_del(&node);                  /* remove node; node->next and ->prev become LIST_POISON */
list_del_init(&node);             /* remove node; reinitialize (safe to re-add or re-check) */
```

`LIST_POISON1` and `LIST_POISON2` are unmapped addresses. Any subsequent dereference of a deleted node's `next`/`prev` pointers causes an oops — a useful debugging property. **Prefer `list_del_init()`** when the node might be accessed after removal (e.g., to check `list_empty()` on it).

### Moving and Splicing

```c
list_move(&node, &new_head);           /* remove from current list, add to head of new_head */
list_move_tail(&node, &new_head);      /* remove, add to tail */
list_splice(&list, &head);             /* graft entire list onto head */
list_splice_init(&list, &head);        /* same, but reinitialize source list */
```

### Traversal

**Basic traversal (read-only or non-deleting):**

```c
struct list_head *pos;

list_for_each(pos, &head) {
    struct my_obj *obj = list_entry(pos, struct my_obj, node);
    /* list_entry is an alias for container_of */
}
```

**Typed entry traversal (preferred, skips manual `container_of`):**

```c
struct my_obj *obj;

list_for_each_entry(obj, &head, node) {
    pr_info("data: %d\n", obj->data);
}

list_for_each_entry_reverse(obj, &head, node) {
    /* traverse from tail to head */
}
```

`list_for_each_entry` expands roughly to:
```c
for (obj = list_first_entry(head, typeof(*obj), node);
     &obj->node != (head);
     obj = list_next_entry(obj, node))
```

**Safe traversal — allows deleting the current entry:**

```c
struct my_obj *obj, *tmp;

list_for_each_entry_safe(obj, tmp, &head, node) {
    if (should_remove(obj)) {
        list_del(&obj->node);
        kfree(obj);
    }
}
```

`tmp` holds the next entry before the body executes, so deleting `obj` during the loop is safe. **Do not delete entries other than the current one** in a safe traversal — removing `tmp` or earlier entries corrupts the iterator.

```c
list_for_each_entry_safe_reverse(obj, tmp, &head, node) { ... }
```

### Accessing Specific Elements

```c
struct my_obj *first = list_first_entry(&head, struct my_obj, node);
struct my_obj *last  = list_last_entry(&head, struct my_obj, node);

/* Returns NULL if list is empty, instead of undefined behavior */
struct my_obj *first = list_first_entry_or_null(&head, struct my_obj, node);
```

---

## `hlist_head` / `hlist_node` — Hash Table Lists

For hash tables, each bucket only needs a singly-linked head pointer (not a full `list_head` pair). `hlist_head` saves memory when there are thousands of buckets:

```c
struct hlist_head {
    struct hlist_node *first;
};

struct hlist_node {
    struct hlist_node *next, **pprev;  /* pprev: pointer to pointer, for O(1) deletion */
};
```

The `**pprev` pointer allows deletion without a pointer to the head, keeping deletion O(1) without storing a back-pointer to the head.

### Usage in a Hash Table

```c
#define MY_HTABLE_BITS 8
#define MY_HTABLE_SIZE (1 << MY_HTABLE_BITS)

struct hlist_head htable[MY_HTABLE_SIZE];

/* Initialize all buckets */
for (int i = 0; i < MY_HTABLE_SIZE; i++)
    INIT_HLIST_HEAD(&htable[i]);

/* Insert */
struct my_obj {
    u32 key;
    struct hlist_node hnode;
};

void insert(struct my_obj *obj) {
    unsigned int bucket = hash_32(obj->key, MY_HTABLE_BITS);
    hlist_add_head(&obj->hnode, &htable[bucket]);
}

/* Lookup and traverse */
struct my_obj *obj;
unsigned int bucket = hash_32(key, MY_HTABLE_BITS);

hlist_for_each_entry(obj, &htable[bucket], hnode) {
    if (obj->key == key)
        return obj;
}

/* Delete */
hlist_del(&obj->hnode);           /* leaves next/pprev as POISON */
hlist_del_init(&obj->hnode);      /* reinitializes */
```

Safe traversal during deletion:
```c
struct my_obj *obj;
struct hlist_node *tmp;

hlist_for_each_entry_safe(obj, tmp, &htable[bucket], hnode) {
    if (expired(obj)) {
        hlist_del(&obj->hnode);
        kfree(obj);
    }
}
```

The kernel's built-in hash tables (`include/linux/hashtable.h`) provide `DEFINE_HASHTABLE`, `hash_add`, `hash_del`, `hash_for_each`, `hash_for_each_possible` — prefer these over manual `hlist` management.

---

## `llist` — Lock-Less Singly-Linked List

Defined in `include/linux/llist.h`. Uses a single atomic pointer for the head, supporting **concurrent push** from multiple producers without a lock, and **bulk pop** by a single consumer.

```c
struct llist_head {
    struct llist_node *first;  /* atomic, updated with cmpxchg */
};

struct llist_node {
    struct llist_node *next;
};
```

### Operations

```c
INIT_LLIST_HEAD(&lhead);

/* Push — safe from any context, any CPU, concurrently */
llist_add(&node, &lhead);

/* Pop all nodes atomically — single consumer */
struct llist_node *list = llist_del_all(&lhead);

/* Pop one node */
struct llist_node *node = llist_del_first(&lhead);
```

`llist_add()` uses `cmpxchg` to atomically update the head pointer. Multiple producers can push concurrently without contention beyond the cmpxchg retry loop. `llist_del_all()` atomically replaces the head with NULL, returning the entire chain for the consumer to process.

### Traversal of a Popped List

```c
struct llist_node *batch = llist_del_all(&lhead);
struct my_obj *obj;

llist_for_each_entry(obj, batch, lnode) {
    process(obj);
}
```

Note: elements come out in LIFO order (last pushed = first in the returned list).

**Use cases:** deferred work queues, per-CPU pending lists drained by a worker, any pattern where many producers push and a single consumer periodically drains.

---

## RCU-Protected Lists

When a list is read frequently and updated rarely, wrapping it in RCU allows readers to proceed without any locking. Defined in `include/linux/rculist.h`.

### Inserting Under RCU

Writers must hold a lock (spinlock or mutex) to serialize with each other, but readers need only be in an RCU read-side critical section:

```c
spinlock_t list_lock;
LIST_HEAD(rcu_list);

/* Writer: add */
spin_lock(&list_lock);
list_add_rcu(&new_obj->node, &rcu_list);
spin_unlock(&list_lock);

/* Writer: delete */
spin_lock(&list_lock);
list_del_rcu(&obj->node);
spin_unlock(&list_lock);
synchronize_rcu();    /* wait for readers to finish, then free */
kfree(obj);
```

`list_add_rcu()` uses `rcu_assign_pointer()` semantics: ensures the new node's contents are visible to all CPUs before the node becomes reachable from the list.

`list_del_rcu()` unlike `list_del()` does **not** poison the `next` pointer — readers may still hold a reference to `obj->node.next` after the deletion. The object is freed only after `synchronize_rcu()` (or via a `call_rcu()` callback).

### Reading Under RCU

```c
rcu_read_lock();
struct my_obj *obj;

list_for_each_entry_rcu(obj, &rcu_list, node) {
    if (obj->key == target_key) {
        /* obj is stable until rcu_read_unlock */
        process(obj);
        break;
    }
}

rcu_read_unlock();
```

`list_for_each_entry_rcu()` uses `rcu_dereference()` internally to safely read each `next` pointer. Never dereference list pointers inside an RCU list without this macro.

### RCU List with `hlist`

```c
hlist_add_head_rcu(&obj->hnode, &htable[bucket]);  /* writer, under lock */
hlist_del_rcu(&obj->hnode);                         /* writer, under lock */

/* Reader */
rcu_read_lock();
hlist_for_each_entry_rcu(obj, &htable[bucket], hnode) {
    if (obj->key == key) { ... }
}
rcu_read_unlock();
```

---

## Common Pitfalls

### 1. Forgetting `list_del_init` — Dangling Pointers

```c
/* BAD: list_del leaves LIST_POISON in next/prev */
list_del(&obj->node);
/* ... later ... */
if (list_empty(&obj->node))   /* CRASH: dereferences LIST_POISON */
    ...

/* GOOD: list_del_init leaves node in a valid empty state */
list_del_init(&obj->node);
if (list_empty(&obj->node))   /* safe: returns true */
    ...
```

If you ever need to check whether an object is on a list or call `list_empty` on a node, use `list_del_init` for removal.

### 2. Modifying a List During Non-Safe Traversal

```c
/* BAD: deleting obj while iterating without _safe */
list_for_each_entry(obj, &head, node) {
    if (should_remove(obj)) {
        list_del(&obj->node);  /* corrupts iterator — next traversal step is undefined */
        kfree(obj);
    }
}

/* GOOD: use _safe variant */
list_for_each_entry_safe(obj, tmp, &head, node) {
    if (should_remove(obj)) {
        list_del(&obj->node);
        kfree(obj);
    }
}
```

### 3. Not Protecting List Operations with a Lock

`list_add` and `list_del` are **not atomic**. Concurrent modifications without a lock cause lost updates and corruption. Either:
- Use a spinlock around all modifications
- Use `llist` for multi-producer push
- Use RCU patterns for read-heavy lists

### 4. Accessing an RCU List Outside `rcu_read_lock`

```c
/* BAD: no RCU read-side protection */
struct my_obj *obj = list_first_entry_rcu(&rcu_list, struct my_obj, node);
/* obj may be freed immediately by a concurrent writer */

/* GOOD */
rcu_read_lock();
struct my_obj *obj = list_first_entry_rcu(&rcu_list, struct my_obj, node);
/* use obj */
rcu_read_unlock();
```

`lockdep` and `CONFIG_PROVE_RCU` can detect these violations at runtime.

### 5. Freeing Before `synchronize_rcu`

```c
/* BAD: free immediately after list_del_rcu */
spin_lock(&lock);
list_del_rcu(&obj->node);
spin_unlock(&lock);
kfree(obj);   /* BAD: existing readers still have pointers to obj */

/* GOOD: wait for readers */
spin_lock(&lock);
list_del_rcu(&obj->node);
spin_unlock(&lock);
synchronize_rcu();
kfree(obj);

/* GOOD alternative: use call_rcu for asynchronous free */
spin_lock(&lock);
list_del_rcu(&obj->node);
spin_unlock(&lock);
call_rcu(&obj->rcu_head, obj_free_rcu);  /* free after grace period */
```

### 6. Using `list_for_each_entry` on an `hlist` (or vice versa)

`list_for_each_entry` and `hlist_for_each_entry` are not interchangeable. The struct types differ and the iteration logic differs. The compiler will not always catch this.

---

## Choosing the Right List

| Situation | Use |
|-----------|-----|
| General-purpose doubly-linked list | `list_head` |
| Hash table buckets (memory-sensitive) | `hlist_head` |
| Multi-producer push, single-consumer drain | `llist` |
| Read-heavy, rarely updated | RCU + `list_head` / `hlist_head` |
| Intrusive red-black tree (ordered) | `rb_root` / `rb_node` (`include/linux/rbtree.h`) |
| Priority queue (timers, RT sched) | `timerqueue`, `rb_root` |
