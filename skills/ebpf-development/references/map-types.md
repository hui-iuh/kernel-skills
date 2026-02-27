# BPF Map Types — Complete Reference

## Choosing the Right Map Type

```
Single value per key, any key type?
├── O(1) expected → BPF_MAP_TYPE_HASH
├── Integer key, small range → BPF_MAP_TYPE_ARRAY (pre-allocated, faster)
└── Need automatic eviction → BPF_MAP_TYPE_LRU_HASH

Need per-CPU data (no synchronization)?
├── Integer key → BPF_MAP_TYPE_PERCPU_ARRAY
└── Arbitrary key → BPF_MAP_TYPE_PERCPU_HASH

Output events to userspace?
├── Kernel >= 5.8 → BPF_MAP_TYPE_RINGBUF (preferred)
└── Older → BPF_MAP_TYPE_PERF_EVENT_ARRAY

Stack traces?
└── BPF_MAP_TYPE_STACK_TRACE

Tail calls / program chaining?
└── BPF_MAP_TYPE_PROG_ARRAY

XDP packet redirection?
├── To another interface → BPF_MAP_TYPE_DEVMAP
├── To specific CPU → BPF_MAP_TYPE_CPUMAP
└── To AF_XDP socket → BPF_MAP_TYPE_XSKMAP

Need per-socket/task/inode local data?
└── BPF_MAP_TYPE_{SK,TASK,INODE}_STORAGE (no key, attached to object)

IP prefix matching (firewall rules)?
└── BPF_MAP_TYPE_LPM_TRIE
```

---

## BPF_MAP_TYPE_HASH

Classic hash map with string/struct keys.

```c
struct {
    __uint(type, BPF_MAP_TYPE_HASH);
    __uint(max_entries, 10240);
    __type(key, u32);          // can be any fixed-size type
    __type(value, u64);
} pid_bytes SEC(".maps");

// Operations
u32 pid = bpf_get_current_pid_tgid() >> 32;
u64 *bytes = bpf_map_lookup_elem(&pid_bytes, &pid);
if (!bytes) {
    u64 zero = 0;
    bpf_map_update_elem(&pid_bytes, &pid, &zero, BPF_NOEXIST);
    bytes = bpf_map_lookup_elem(&pid_bytes, &pid);
    if (!bytes) return 0;
}
__sync_fetch_and_add(bytes, 1);  // atomic increment
```

**Properties:**
- Pre-allocated: No — memory allocated on first insert
- Locking: Per-bucket spinlock (auto, not exposed to BPF)
- Time complexity: O(1) expected, O(n) worst case

---

## BPF_MAP_TYPE_ARRAY

Fixed-size array indexed by integer 0..max_entries-1.

```c
struct {
    __uint(type, BPF_MAP_TYPE_ARRAY);
    __uint(max_entries, 256);
    __type(key, u32);
    __type(value, u64);
} counters SEC(".maps");

// Lookup never fails for valid index
u32 key = syscall_nr;  // must be < 256
u64 *cnt = bpf_map_lookup_elem(&counters, &key);
if (cnt) (*cnt)++;
```

**Properties:**
- Pre-allocated: Yes — all `max_entries` slots allocated at creation
- Delete: Not supported (`bpf_map_delete_elem` zeroes the value)
- Key must be `u32` always
- **Cannot be resized after creation** — set correct size at program open time

---

## BPF_MAP_TYPE_PERCPU_HASH / PERCPU_ARRAY

Same as HASH/ARRAY but each CPU has its own copy. No cross-CPU synchronization needed.

```c
struct {
    __uint(type, BPF_MAP_TYPE_PERCPU_ARRAY);
    __uint(max_entries, 1);
    __type(key, u32);
    __type(value, u64);
} total_bytes SEC(".maps");

// BPF side: each CPU reads/writes its own slot
u32 key = 0;
u64 *cnt = bpf_map_lookup_elem(&total_bytes, &key);
if (cnt) (*cnt) += bytes_read;
```

**Userspace side:** Reading a per-CPU value returns one value per possible CPU:
```c
// Userspace: sum all CPUs
int ncpus = libbpf_num_possible_cpus();
u64 *values = malloc(sizeof(u64) * ncpus);
bpf_map_lookup_elem(fd, &key, values);
u64 total = 0;
for (int i = 0; i < ncpus; i++) total += values[i];
```

**When to use:** Counters and accumulators where you'll sum from userspace. Eliminates map lock contention.

---

## BPF_MAP_TYPE_LRU_HASH / LRU_PERCPU_HASH

Like HASH but automatically evicts least-recently-used entries when full.

```c
struct {
    __uint(type, BPF_MAP_TYPE_LRU_HASH);
    __uint(max_entries, 65536);  // never fails with ENOMEM
    __type(key, u32);
    __type(value, struct conn_info);
} connections SEC(".maps");
```

**When to use:** Tracking per-connection or per-flow state where you don't know the upper bound and some staleness is acceptable. `max_entries` becomes a budget, not a hard limit.

---

## BPF_MAP_TYPE_RINGBUF (Kernel 5.8+)

The preferred output channel for BPF→userspace event streaming.

```c
struct {
    __uint(type, BPF_MAP_TYPE_RINGBUF);
    __uint(max_entries, 1 << 20);  // 1 MB, must be power of 2
} events SEC(".maps");

struct event {
    u32 pid;
    u64 latency_ns;
    char comm[16];
};

// In BPF program:
struct event *e = bpf_ringbuf_reserve(&events, sizeof(*e), 0);
if (!e) return 0;  // buffer full

e->pid = bpf_get_current_pid_tgid() >> 32;
e->latency_ns = bpf_ktime_get_ns() - start;
bpf_get_current_comm(e->comm, sizeof(e->comm));

bpf_ringbuf_submit(e, 0);  // or bpf_ringbuf_discard(e, 0) to cancel
```

**Userspace (libbpf):**
```c
static int handle_event(void *ctx, void *data, size_t size) {
    struct event *e = data;
    printf("pid=%d latency=%llu comm=%s\n", e->pid, e->latency_ns, e->comm);
    return 0;
}

struct ring_buffer *rb = ring_buffer__new(
    bpf_map__fd(skel->maps.events),
    handle_event, NULL, NULL);

while (!done)
    ring_buffer__poll(rb, 100 /* ms */);

ring_buffer__free(rb);
```

**Advantages over PERF_EVENT_ARRAY:**
- Single shared ring buffer (not per-CPU)
- No per-CPU polling complexity
- Zero-copy: data written directly to shared memory
- Ordering guaranteed across CPUs (by submission time)

---

## BPF_MAP_TYPE_PERF_EVENT_ARRAY (Pre-5.8 fallback)

```c
struct {
    __uint(type, BPF_MAP_TYPE_PERF_EVENT_ARRAY);
    __uint(key_size, sizeof(u32));
    __uint(value_size, sizeof(u32));
} events SEC(".maps");

// BPF: output event to current CPU's perf buffer
bpf_perf_event_output(ctx, &events, BPF_F_CURRENT_CPU, &e, sizeof(e));
```

**Userspace (libbpf):**
```c
struct perf_buffer *pb = perf_buffer__new(
    bpf_map__fd(skel->maps.events),
    8,  // pages per CPU
    handle_event, handle_lost, NULL, NULL);

while (!done)
    perf_buffer__poll(pb, 100);

perf_buffer__free(pb);
```

---

## BPF_MAP_TYPE_STACK_TRACE

Store and retrieve kernel stack traces.

```c
struct {
    __uint(type, BPF_MAP_TYPE_STACK_TRACE);
    __uint(max_entries, 1024);
    __uint(key_size, sizeof(u32));
    __uint(value_size, PERF_MAX_STACK_DEPTH * sizeof(u64));
} stacks SEC(".maps");

// Capture stack ID (key into map)
u64 stack_id = bpf_get_stackid(ctx, &stacks, 0);
// stack_id < 0 means error
// BPF_F_USER_STACK flag for userspace stack
// BPF_F_SKIP_FIELD_POS to skip current frame
```

**Userspace:** Look up the stack ID to get an array of instruction pointers, then use `ksym` to symbolize.

---

## BPF_MAP_TYPE_PROG_ARRAY (Tail Calls)

Table of BPF programs for tail-call chaining.

```c
struct {
    __uint(type, BPF_MAP_TYPE_PROG_ARRAY);
    __uint(max_entries, 32);
    __type(key, u32);
    __type(value, u32);  // program file descriptors
} prog_array SEC(".maps");

// In BPF program — jumps to program at index 1, does NOT return
bpf_tail_call(ctx, &prog_array, 1);
// If tail call fails (no prog at that index), execution continues here
```

**Userspace:** Populate with `bpf_map_update_elem(fd, &idx, &prog_fd, 0)`.

---

## Local Storage Maps (Kernel 5.x+)

Per-object storage with no key lookup overhead.

```c
// Per-socket storage (kernel 5.2+)
struct {
    __uint(type, BPF_MAP_TYPE_SK_STORAGE);
    __uint(map_flags, BPF_F_NO_PREALLOC);
    __type(key, int);
    __type(value, struct my_sock_data);
} sock_data SEC(".maps");

// Per-task storage (kernel 5.11+)
struct {
    __uint(type, BPF_MAP_TYPE_TASK_STORAGE);
    __uint(map_flags, BPF_F_NO_PREALLOC);
    __type(key, int);
    __type(value, struct task_data);
} task_data SEC(".maps");

// Usage in BPF program:
struct task_struct *task = bpf_get_current_task_btf();
struct task_data *data = bpf_task_storage_get(&task_data, task, 0,
                                              BPF_LOCAL_STORAGE_GET_F_CREATE);
if (!data) return 0;
data->count++;
```

**When to use:** Replace hash maps keyed by socket/task when you need guaranteed O(1) and automatic cleanup when the object is freed.

---

## BPF_MAP_TYPE_LPM_TRIE

Longest prefix match for IP routing rules.

```c
struct ipv4_lpm_key {
    __u32 prefixlen;  // prefix length (0-32)
    __u32 data;       // IP address in network byte order
};

struct {
    __uint(type, BPF_MAP_TYPE_LPM_TRIE);
    __uint(max_entries, 4096);
    __uint(map_flags, BPF_F_NO_PREALLOC);
    __type(key, struct ipv4_lpm_key);
    __type(value, u32);  // route metric or action
} routing_table SEC(".maps");

// Lookup: finds most specific matching prefix
struct ipv4_lpm_key key = {
    .prefixlen = 32,
    .data = ip_addr,
};
u32 *action = bpf_map_lookup_elem(&routing_table, &key);
```

---

## Map Update Flags

```c
bpf_map_update_elem(&map, &key, &value, flags);
```

| Flag | Value | Behavior |
|---|---|---|
| `BPF_ANY` | 0 | Create or update (upsert) |
| `BPF_NOEXIST` | 1 | Create only; fail if key exists |
| `BPF_EXIST` | 2 | Update only; fail if key missing |

---

## Map Pinning (Persistence)

```bash
# Pin a map to the BPF filesystem (persists after program exits)
bpftool map pin id 42 /sys/fs/bpf/my_map

# Load program using a pinned map
bpftool prog load my.bpf.o /sys/fs/bpf/prog pinmaps /sys/fs/bpf/
```

In libbpf:
```c
bpf_map__set_pin_path(skel->maps.my_map, "/sys/fs/bpf/my_map");
```
