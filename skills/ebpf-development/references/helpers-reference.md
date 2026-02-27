# BPF Helper Functions Reference

Helper functions are the BPF program's interface to the kernel. They're called like regular C functions and are type-checked by the verifier.

## Process and Thread Information

```c
// Get PID and TID (upper/lower 32 bits of u64)
u64 pid_tgid = bpf_get_current_pid_tgid();
u32 tgid = pid_tgid >> 32;    // POSIX process ID (matches getpid())
u32 tid  = (u32)pid_tgid;     // Thread ID (matches gettid())

// Get UID and GID
u64 uid_gid = bpf_get_current_uid_gid();
u32 uid = (u32)uid_gid;
u32 gid = uid_gid >> 32;

// Get process name (null-terminated, max TASK_COMM_LEN=16 bytes)
char comm[TASK_COMM_LEN];
bpf_get_current_comm(comm, sizeof(comm));

// Get typed pointer to current task_struct (kernel 5.10+, CO-RE)
struct task_struct *task = bpf_get_current_task_btf();

// Get raw (untyped) pointer to current task_struct (any kernel)
struct task_struct *task = (struct task_struct *)bpf_get_current_task();

// Get cgroup ID of current process
u64 cgid = bpf_get_current_cgroup_id();
```

---

## Time

```c
// Monotonic time since boot (nanoseconds, does NOT count suspend)
u64 ns = bpf_ktime_get_ns();

// Monotonic time since boot (includes suspend, kernel 5.7+)
u64 ns = bpf_ktime_get_boot_ns();

// TAI (International Atomic Time, kernel 5.18+)
u64 ns = bpf_ktime_get_tai_ns();

// Coarse monotonic (faster, less accurate)
u64 ns = bpf_ktime_get_coarse_ns();  // kernel 5.11+
```

**Latency measurement pattern:**
```c
// Store start time in a map
u64 start = bpf_ktime_get_ns();
bpf_map_update_elem(&start_times, &key, &start, BPF_ANY);

// In the return probe:
u64 *start = bpf_map_lookup_elem(&start_times, &key);
if (start) {
    u64 latency = bpf_ktime_get_ns() - *start;
    bpf_map_delete_elem(&start_times, &key);
}
```

---

## Memory Reads (Use these, NOT direct dereference)

```c
// Read from kernel memory (any pointer in kernel space)
int bpf_probe_read_kernel(void *dst, u32 size, const void *src);

// Read from userspace memory (pointer from user process)
int bpf_probe_read_user(void *dst, u32 size, const void *src);

// Read null-terminated string from kernel memory
int bpf_probe_read_kernel_str(void *dst, u32 size, const void *src);

// Read null-terminated string from userspace
int bpf_probe_read_user_str(void *dst, u32 size, const void *src);
```

**Critical rule:** In kprobes and tracepoints, you CANNOT dereference pointers directly. Use these helpers:

```c
// WRONG — will be rejected or panic
const char *filename = (const char *)ctx->args[1];
bpf_printk("file: %s\n", filename);  // ← dereferencing userspace ptr!

// CORRECT
char buf[256];
bpf_probe_read_user_str(buf, sizeof(buf), (const char *)ctx->args[1]);
bpf_printk("file: %s\n", buf);
```

**CO-RE alternative:** `BPF_CORE_READ()` is the right way for kernel structs (not raw `bpf_probe_read_kernel`).

---

## Map Operations

```c
// Look up a value by key (returns NULL if not found)
void *bpf_map_lookup_elem(struct bpf_map *map, const void *key);

// Insert or update a value
int bpf_map_update_elem(struct bpf_map *map, const void *key,
                        const void *value, u64 flags);
// flags: BPF_ANY (0), BPF_NOEXIST (1), BPF_EXIST (2)

// Delete a key-value pair
int bpf_map_delete_elem(struct bpf_map *map, const void *key);

// Push to queue/stack maps
int bpf_map_push_elem(struct bpf_map *map, const void *value, u64 flags);

// Pop from queue/stack maps
int bpf_map_pop_elem(struct bpf_map *map, void *value);

// Peek queue/stack without removing
int bpf_map_peek_elem(struct bpf_map *map, void *value);
```

---

## Ring Buffer Output (Kernel 5.8+)

```c
// Reserve space in ring buffer (returns NULL if full)
void *bpf_ringbuf_reserve(struct bpf_map *ringbuf, u64 size, u64 flags);

// Submit reserved entry to userspace
void bpf_ringbuf_submit(void *data, u64 flags);

// Discard reserved entry (don't send to userspace)
void bpf_ringbuf_discard(void *data, u64 flags);

// Output without reserve (one-shot, copies data)
int bpf_ringbuf_output(struct bpf_map *ringbuf, void *data, u64 size, u64 flags);

// Query available space
u64 bpf_ringbuf_query(struct bpf_map *ringbuf, u64 flags);
// flags: BPF_RB_AVAIL_DATA, BPF_RB_RING_SIZE, BPF_RB_CONS_POS, BPF_RB_PROD_POS
```

---

## Perf Event Output (Pre-5.8 fallback)

```c
// Output data to userspace via perf event buffer
int bpf_perf_event_output(void *ctx, struct bpf_map *map,
                          u64 flags, void *data, u64 size);
// flags: BPF_F_CURRENT_CPU (use current CPU's buffer)

// Read hardware performance counter
int bpf_perf_prog_read_value(struct bpf_perf_event_data *ctx,
                              struct bpf_perf_event_value *buf, u32 buf_size);
```

---

## Stack Traces

```c
// Capture current kernel stack, returns stack ID (key into BPF_MAP_TYPE_STACK_TRACE)
int bpf_get_stackid(void *ctx, struct bpf_map *map, u64 flags);
// flags:
//   BPF_F_USER_STACK  — capture userspace stack instead
//   BPF_F_SKIP_FIELD_POS — skip some frames
//   BPF_F_FAST_STACK_CMP — only compare top of stack

// Get stack as array of u64 addresses (kernel 4.18+)
int bpf_get_stack(void *ctx, void *buf, u32 size, u64 flags);
```

---

## Tail Calls (Program Chaining)

```c
// Jump to another BPF program — does NOT return
int bpf_tail_call(void *ctx, struct bpf_map *prog_array_map, u32 index);
// Returns -1 if no program at index (execution continues)
// Maximum 33 tail call levels (32 + initial)
```

---

## Network Helpers (XDP, TC, Sockets)

```c
// XDP helpers
int bpf_redirect(int ifindex, u64 flags);        // redirect to another interface
int bpf_redirect_map(struct bpf_map *map, u64 key, u64 flags);  // via DEVMAP

// Packet modification (TC/XDP)
int bpf_skb_store_bytes(struct __sk_buff *skb, u32 offset, const void *from, u32 len, u64 flags);
int bpf_skb_load_bytes(const struct __sk_buff *skb, u32 offset, void *to, u32 len);
int bpf_l3_csum_replace(struct __sk_buff *skb, u32 offset, u64 from, u64 to, u64 flags);
int bpf_l4_csum_replace(struct __sk_buff *skb, u32 offset, u64 from, u64 to, u64 flags);

// Socket redirection
int bpf_sk_redirect_map(struct __sk_buff *skb, struct bpf_map *map, u32 key, u64 flags);

// FIB lookup (routing table)
int bpf_fib_lookup(void *ctx, struct bpf_fib_lookup *params, int plen, u32 flags);
```

---

## Random and Hashing

```c
// Pseudo-random number (not cryptographically secure)
u32 rand = bpf_get_prandom_u32();

// Compute hash of data
u32 hash = bpf_get_hash_recalc(struct __sk_buff *skb);

// JHash (Jenkins hash)
u32 h = bpf_jiffies64();  // current jiffies (kernel ticks)
```

---

## Debugging

```c
// Print to trace pipe (visible at /sys/kernel/tracing/trace_pipe)
// HIGH OVERHEAD — only use for debugging
int bpf_printk(const char *fmt, ...);
// Example:
bpf_printk("pid=%d comm=%s bytes=%llu\n", pid, comm, bytes);
```

Read trace output:
```bash
cat /sys/kernel/tracing/trace_pipe
# or
bpftrace -e 'k:vfs_read { printf("%s\n", comm); }'
```

**bpf_printk limitations:**
- Max 3 format arguments (before kernel 5.13; unlimited after)
- Only `%d`, `%i`, `%u`, `%x`, `%ld`, `%lu`, `%lx`, `%lld`, `%llu`, `%llx`, `%s`, `%p`, `%pks`, `%pus`
- Rate-limited by the kernel trace buffer

---

## Kernel Object Helpers (Kernel 5.x+)

```c
// Increment/decrement reference count on kernel objects
long bpf_sk_release(struct bpf_sock *sk);
struct bpf_sock *bpf_sk_lookup_tcp(void *ctx, struct bpf_sock_tuple *tuple,
                                    u32 tuple_size, u64 netns, u64 flags);

// Socket storage
void *bpf_sk_storage_get(struct bpf_map *map, struct bpf_sock *sk,
                          void *value, u64 flags);
int bpf_sk_storage_delete(struct bpf_map *map, struct bpf_sock *sk);

// Task storage (kernel 5.11+)
void *bpf_task_storage_get(struct bpf_map *map, struct task_struct *task,
                            void *value, u64 flags);
int bpf_task_storage_delete(struct bpf_map *map, struct task_struct *task);

// Inode storage (kernel 5.10+)
void *bpf_inode_storage_get(struct bpf_map *map, void *inode,
                             void *value, u64 flags);
```

---

## Timer Helpers (Kernel 5.15+)

```c
// Initialize a BPF timer
int bpf_timer_init(struct bpf_timer *timer, struct bpf_map *map, u64 flags);

// Set callback function
int bpf_timer_set_callback(struct bpf_timer *timer, void *callback_fn);

// Start timer
int bpf_timer_start(struct bpf_timer *timer, u64 nsecs, u64 flags);

// Cancel timer
int bpf_timer_cancel(struct bpf_timer *timer);
```

---

## Looping (Kernel 5.17+)

```c
// Bounded loop with callback
long bpf_loop(u32 nr_loops, void *callback_fn, void *ctx, u64 flags);
// callback signature: int callback(u32 index, void *ctx)
// Return 1 from callback to stop early, 0 to continue

// Example: iterate over map values
static int count_callback(u32 index, void *ctx) {
    u64 *total = ctx;
    (*total)++;
    return 0;  // continue
}

u64 total = 0;
bpf_loop(1000, count_callback, &total, 0);
```
