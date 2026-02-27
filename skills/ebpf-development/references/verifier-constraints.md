# BPF Verifier Constraints — Complete Guide

The BPF verifier statically analyzes every program before loading. Understanding its rules prevents frustrating rejections.

## Verifier Fundamentals

The verifier performs:
1. **Control flow analysis** — all paths must terminate, no unbounded loops (before 5.3)
2. **Type checking** — pointer types tracked at every instruction
3. **Bounds checking** — memory accesses validated before they happen
4. **Register state tracking** — value ranges propagated through all code paths

**Key limits:**
- **1,000,000 instructions** processed (not program size, but simulation steps)
- **512 bytes** stack space per program
- **32 levels** of tail call nesting
- **8 nested BPF-to-BPF function calls**
- **64 BPF registers** (though only r0-r10 are visible; r0=return, r1-r5=args, r6-r9=callee-saved, r10=read-only stack pointer)

---

## Pointer Types and Valid Operations

The verifier tracks the "type" of each register:

| Type | What it points to | Valid operations |
|---|---|---|
| `PTR_TO_CTX` | Program context (e.g., `pt_regs`, `xdp_md`) | Read/write fields allowed by program type |
| `PTR_TO_MAP_VALUE` | Value inside a BPF map | Read/write within bounds |
| `PTR_TO_MAP_VALUE_OR_NULL` | Result of map lookup | Must NULL-check before use |
| `PTR_TO_STACK` | Stack memory | Read/write within 512B limit |
| `PTR_TO_PACKET` | XDP/TC packet data | Must bounds-check vs `data_end` |
| `PTR_TO_PACKET_END` | Packet end pointer | Comparison only |
| `SCALAR_VALUE` | Integer, not a pointer | Arithmetic only |
| `PTR_TO_BTF_ID` | Typed kernel object (CO-RE) | Read fields via `BPF_CORE_READ` |

**Mixing types causes rejection.** You cannot cast a map value pointer to a packet pointer.

---

## Common Error 1: Null Pointer Dereference

```
R1 type=map_value_or_null expected=map_value
invalid mem access 'map_value_or_null'
```

**Root cause:** Using a map lookup result without checking for NULL.

```c
// WRONG
u64 *val = bpf_map_lookup_elem(&map, &key);
*val += 1;  // verifier rejects: val could be NULL

// CORRECT
u64 *val = bpf_map_lookup_elem(&map, &key);
if (!val)
    return 0;
*val += 1;  // now verifier knows val is non-NULL
```

**Also required for:** `bpf_ringbuf_reserve()`, `bpf_task_storage_get()` with `BPF_LOCAL_STORAGE_GET_F_CREATE=0`.

---

## Common Error 2: Unbounded Loop

```
back-edge from insn X to Y
BPF program is too large. Processed 1000001 insns
```

**Root cause:** Loop without provable termination or with too many iterations.

```c
// WRONG — n is not a verifier-known constant
int n = bpf_map_lookup_elem(&config, &zero);
for (int i = 0; i < *n; i++) { ... }

// CORRECT option 1 — add explicit bound
for (int i = 0; i < MAX_ITERS && i < *n; i++) { ... }

// CORRECT option 2 — use bpf_loop helper (5.17+)
long bpf_loop(u32 nr_loops, void *callback, void *ctx, u64 flags);
```

**For fixed-count loops use `#pragma unroll`:**
```c
#pragma unroll
for (int i = 0; i < 8; i++) {
    // verifier sees 8 copies of this body
}
```

**Bounded loops (5.3+):** The verifier can verify loops that provably terminate within instruction limit using range analysis. But the loop body must be simple enough for the verifier to analyze.

---

## Common Error 3: Stack Overflow

```
Looks like the BPF stack limit of 512 bytes is exceeded.
Try to inline the code or avoid recursion.
```

**Root cause:** Large local variables or deep call chains consuming the 512B stack.

**Stack usage checklist:**
- Each `struct event` on the stack costs `sizeof(struct event)` bytes
- Function calls add a stack frame (~8-16 bytes overhead)
- Remember that all open branches share the same stack budget

**Fix: per-CPU array as scratch buffer**
```c
// Declare a scratch map
struct {
    __uint(type, BPF_MAP_TYPE_PERCPU_ARRAY);
    __uint(max_entries, 1);
    __type(key, u32);
    __type(value, struct large_event);  // can be 4KB+
} scratch SEC(".maps");

// In your program:
u32 zero = 0;
struct large_event *e = bpf_map_lookup_elem(&scratch, &zero);
if (!e) return 0;
// now use e-> instead of stack allocation
bpf_perf_event_output(ctx, &events, BPF_F_CURRENT_CPU, e, sizeof(*e));
```

---

## Common Error 4: Invalid Packet Bounds

```
invalid access to packet, off=14 size=20, R2(id=0,off=14,r=14) is beyond packet limit
```

**Root cause:** XDP/TC programs access packet data without bounds checking.

**Every packet field access requires a bounds check first:**
```c
SEC("xdp")
int parse_packet(struct xdp_md *ctx) {
    void *data = (void *)(long)ctx->data;
    void *data_end = (void *)(long)ctx->data_end;

    // Check Ethernet header fits
    struct ethhdr *eth = data;
    if ((void *)(eth + 1) > data_end)
        return XDP_PASS;

    // Check IP header fits
    if (eth->h_proto != htons(ETH_P_IP))
        return XDP_PASS;

    struct iphdr *ip = (void *)(eth + 1);
    if ((void *)(ip + 1) > data_end)
        return XDP_PASS;

    // Now safe to access ip->saddr, ip->daddr, etc.
    return XDP_PASS;
}
```

**Rule:** After any pointer arithmetic, verify `ptr + size <= data_end` before dereferencing.

---

## Common Error 5: Register Type Mismatch

```
R0 !read_ok
cannot pass map_type 14 into func bpf_map_update_elem#2
```

**Root cause:** Wrong type passed to a helper, or not all code paths set `r0` (return value).

```c
// WRONG — not all paths return
SEC("xdp")
int bad_prog(struct xdp_md *ctx) {
    if (some_condition()) {
        return XDP_PASS;
    }
    // verifier: what if condition is false? r0 undefined!
}

// CORRECT
SEC("xdp")
int good_prog(struct xdp_md *ctx) {
    if (some_condition()) {
        return XDP_PASS;
    }
    return XDP_PASS;  // all paths return
}
```

---

## Common Error 6: Writing to Read-Only Map

```
write into map forbidden, value is read-only
```

**Root cause:** Attempting to write to `.rodata` section or read-only map values.

`skel->rodata->my_var` can only be set between `__open()` and `__load()`. After load, it's immutable.

---

## Common Error 7: Invalid Context Access

```
invalid bpf_context access off=8 size=4
```

**Root cause:** Accessing a context field that is not allowed for this program type, or accessing it with wrong size.

Each program type has a specific set of readable/writable context fields. For example, `struct xdp_md` has `data`, `data_end`, `data_meta`, `ingress_ifindex`, `rx_queue_index`, `egress_ifindex`. Accessing any other offset is rejected.

---

## Understanding the Verifier Log

Enable verbose verifier output:
```c
// In userspace (libbpf)
struct bpf_object_open_opts opts = {
    .sz = sizeof(opts),
    .kernel_log_level = 2,  // 1=errors only, 2=verbose
};
skel = my_prog_bpf__open_opts(&opts);
```

Or with bpftool:
```bash
bpftool prog load my_prog.bpf.o /sys/fs/bpf/my_prog 2>&1 | head -100
```

The log shows register state at each instruction:
```
0: (85) call bpf_get_current_pid_tgid#14
 ; u64 pid_tgid = bpf_get_current_pid_tgid();
1: (b7) r1 = 0                          ; r1=0
2: (63) *(u32 *)(r10 -4) = r1           ; *(u32 *)(fp-4)=0
```

---

## Verifier Workarounds and Patterns

### Helping the verifier understand pointer validity

```c
// Explicit check to assert non-null after complex conditions
struct foo *ptr = get_ptr();
if (!ptr)
    return 0;

// barrier_var() prevents dead-code elimination that removes checks
barrier_var(ptr);
if (!ptr)
    return 0;
```

### Avoiding false "unbounded" loop detection

```c
// Use volatile comparison or explicit bound:
u32 len = BPF_CORE_READ(skb, len);
if (len > MAX_LEN)
    len = MAX_LEN;

for (int i = 0; i < len; i++) { ... }
```

### Splitting complex programs with tail calls

```c
// prog_array map for tail calls
struct {
    __uint(type, BPF_MAP_TYPE_PROG_ARRAY);
    __uint(max_entries, 16);
    __type(key, u32);
    __type(value, u32);
} jmp_table SEC(".maps");

// From one program, jump to another to avoid instruction limit
bpf_tail_call(ctx, &jmp_table, PROG_IDX_PHASE2);
// tail call does not return — execution continues in called program
```

### Using BPF-to-BPF function calls

```c
// Helper functions reduce code duplication without increasing stack depth excessively
static __always_inline int parse_ip(void *data, void *data_end, struct iphdr **ip_out) {
    struct iphdr *ip = data;
    if ((void *)(ip + 1) > data_end)
        return -1;
    *ip_out = ip;
    return 0;
}
```

Use `__always_inline` — the verifier needs to see the inlined code to verify bounds.

---

## Verifier Behavior by Kernel Version

| Feature | Kernel | Impact |
|---|---|---|
| Bounded loops | 5.3 | Loops with provable termination allowed |
| BPF-to-BPF calls | 4.16 | Up to 8 levels deep |
| Global functions | 5.5 | Functions with BTF type verification |
| `bpf_loop` helper | 5.17 | Replaces manual bounded loops |
| Signed division | 5.7 | `BPF_SDIV`, `BPF_SMOD` opcodes |
| 64-bit pointer arithmetic | all | `PTR_TO_MAP_VALUE + const` tracked correctly |
