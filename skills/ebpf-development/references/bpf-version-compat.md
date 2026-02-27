# BPF Feature Availability by Kernel Version

When writing BPF programs, always confirm the target kernel version. This table shows when each feature became available.

## Map Types

| Map Type | Min Kernel | Notes |
|---|---|---|
| `BPF_MAP_TYPE_HASH` | 3.19 | Basic hash map |
| `BPF_MAP_TYPE_ARRAY` | 3.19 | Fixed-size array |
| `BPF_MAP_TYPE_PROG_ARRAY` | 4.2 | Tail call table |
| `BPF_MAP_TYPE_PERF_EVENT_ARRAY` | 4.3 | Output to userspace via perf |
| `BPF_MAP_TYPE_PERCPU_HASH` | 4.6 | Per-CPU hash |
| `BPF_MAP_TYPE_PERCPU_ARRAY` | 4.6 | Per-CPU array |
| `BPF_MAP_TYPE_STACK_TRACE` | 4.6 | Stack ID → stack trace |
| `BPF_MAP_TYPE_CGROUP_ARRAY` | 4.8 | Cgroup file descriptors |
| `BPF_MAP_TYPE_LRU_HASH` | 4.10 | Auto-evicting hash |
| `BPF_MAP_TYPE_LRU_PERCPU_HASH` | 4.10 | Per-CPU LRU hash |
| `BPF_MAP_TYPE_LPM_TRIE` | 4.11 | Longest prefix match trie |
| `BPF_MAP_TYPE_ARRAY_OF_MAPS` | 4.12 | Map-in-map |
| `BPF_MAP_TYPE_HASH_OF_MAPS` | 4.12 | Map-in-map (hash) |
| `BPF_MAP_TYPE_DEVMAP` | 4.14 | XDP redirect to network device |
| `BPF_MAP_TYPE_SOCKMAP` | 4.14 | Socket maps |
| `BPF_MAP_TYPE_CPUMAP` | 4.15 | XDP redirect to CPU |
| `BPF_MAP_TYPE_XSKMAP` | 4.18 | AF_XDP sockets |
| `BPF_MAP_TYPE_SOCKHASH` | 4.18 | Hash-based socket map |
| `BPF_MAP_TYPE_REUSEPORT_SOCKARRAY` | 4.19 | SO_REUSEPORT socket selection |
| `BPF_MAP_TYPE_QUEUE` | 4.20 | FIFO queue |
| `BPF_MAP_TYPE_STACK` | 4.20 | LIFO stack |
| `BPF_MAP_TYPE_SK_STORAGE` | 5.2 | Per-socket local storage |
| `BPF_MAP_TYPE_DEVMAP_HASH` | 5.4 | Hash-based devmap |
| **`BPF_MAP_TYPE_RINGBUF`** | **5.8** | **Ring buffer — preferred output** |
| `BPF_MAP_TYPE_INODE_STORAGE` | 5.10 | Per-inode local storage |
| `BPF_MAP_TYPE_TASK_STORAGE` | 5.11 | Per-task local storage |
| `BPF_MAP_TYPE_BLOOM_FILTER` | 5.16 | Probabilistic membership test |
| `BPF_MAP_TYPE_USER_RINGBUF` | 6.1 | Userspace→kernel ring buffer |
| `BPF_MAP_TYPE_CGRP_STORAGE` | 6.2 | Per-cgroup local storage |
| `BPF_MAP_TYPE_ARENA` | 6.9 | Shared BPF/userspace memory region |

## Program Types

| Program Type | Min Kernel | Notes |
|---|---|---|
| `BPF_PROG_TYPE_SOCKET_FILTER` | 3.19 | Classic socket filter |
| `BPF_PROG_TYPE_KPROBE` | 4.1 | Dynamic kernel probes |
| `BPF_PROG_TYPE_SCHED_CLS` / `TC` | 4.1 | Traffic control classifier |
| `BPF_PROG_TYPE_XDP` | 4.8 | Express data path |
| `BPF_PROG_TYPE_PERF_EVENT` | 4.9 | Perf events |
| `BPF_PROG_TYPE_CGROUP_SKB` | 4.10 | Per-cgroup socket buffer |
| `BPF_PROG_TYPE_TRACEPOINT` | 4.7 | Kernel tracepoints |
| `BPF_PROG_TYPE_RAW_TRACEPOINT` | 4.17 | Raw tracepoints (lower overhead) |
| `BPF_PROG_TYPE_SOCK_OPS` | 4.13 | TCP socket operations |
| `BPF_PROG_TYPE_SK_MSG` | 4.17 | Socket message filtering |
| `BPF_PROG_TYPE_CGROUP_SOCK_ADDR` | 4.17 | Cgroup socket address rewrite |
| `BPF_PROG_TYPE_FLOW_DISSECTOR` | 4.20 | Network flow dissection |
| `BPF_PROG_TYPE_CGROUP_SYSCTL` | 5.2 | Per-cgroup sysctl access |
| `BPF_PROG_TYPE_RAW_TRACEPOINT_WRITABLE` | 5.2 | Writable raw tracepoints |
| **`BPF_PROG_TYPE_TRACING`** (fentry/fexit) | **5.5** | **BTF-based function tracing** |
| `BPF_PROG_TYPE_STRUCT_OPS` | 5.6 | Kernel struct operation override |
| **`BPF_PROG_TYPE_LSM`** | **5.7** | **Linux Security Module hooks** |
| `BPF_PROG_TYPE_SK_LOOKUP` | 5.9 | Custom socket lookup |
| `BPF_PROG_TYPE_SYSCALL` | 5.14 | Syscall programs |

## Core Features

| Feature | Min Kernel | Config Required | Notes |
|---|---|---|---|
| BTF (BPF Type Format) | 4.18 | `CONFIG_DEBUG_INFO_BTF` | Basic BTF support |
| **CO-RE** | **5.2** | **`CONFIG_DEBUG_INFO_BTF=y`** | **Compile Once, Run Everywhere** |
| **vmlinux.h generation** | **5.2** | `CONFIG_DEBUG_INFO_BTF=y` | Via `bpftool btf dump` |
| fentry/fexit | 5.5 | `CONFIG_DEBUG_INFO_BTF=y` | BTF-based function hooks |
| Global variables in BPF | 5.5 | — | `.rodata`, `.bss`, `.data` sections |
| BPF link | 5.7 | — | Persistent attachment via `bpf_link` |
| BPF LSM | 5.7 | `CONFIG_BPF_LSM=y` | LSM hook programs |
| **Ringbuf** | **5.8** | — | **`BPF_MAP_TYPE_RINGBUF`** |
| **`bpf_get_current_task_btf()`** | **5.10** | `CONFIG_DEBUG_INFO_BTF=y` | Returns typed `task_struct *` |
| Task local storage | 5.11 | — | Per-task data without hash map |
| **`bpf_kfuncs`** (kernel functions) | **5.13+** | Per-kfunc varies | Kernel function calls from BPF |
| `bpf_timer` | 5.15 | — | BPF-managed timers |
| `bpf_dynptr` | 5.19 | — | Dynamic memory pointers |
| BPF exceptions (`bpf_throw`) | 6.5 | — | Error handling via exceptions |
| `bpf_wq` (work queues) | 6.8 | — | Deferred work from BPF |
| **`bpf_arena`** | **6.9** | — | **Shared BPF/userspace memory** |
| **`sched_ext`** (BPF scheduler) | **6.11** | `CONFIG_SCHED_CLASS_EXT=y` | **Full CPU scheduler in BPF** |

## Helpers by Version

### Key helpers introduced in each version

**4.x era:**
- `bpf_map_lookup_elem`, `bpf_map_update_elem`, `bpf_map_delete_elem` (3.19)
- `bpf_probe_read` (4.1) — reads kernel memory safely
- `bpf_ktime_get_ns` (4.1)
- `bpf_get_current_pid_tgid`, `bpf_get_current_uid_gid` (4.2)
- `bpf_get_current_comm` (4.2)
- `bpf_tail_call` (4.2)
- `bpf_perf_event_output` (4.4)
- `bpf_get_stackid` (4.6)
- `bpf_redirect` (4.4)
- `bpf_clone_redirect` (4.4)

**5.x era:**
- `bpf_probe_read_user`, `bpf_probe_read_kernel` (5.5) — replaces `bpf_probe_read` for clarity
- `bpf_probe_read_user_str`, `bpf_probe_read_kernel_str` (5.5)
- `bpf_ringbuf_output`, `bpf_ringbuf_reserve`, `bpf_ringbuf_submit`, `bpf_ringbuf_discard` (5.8)
- `bpf_get_current_task_btf` (5.10) — typed task_struct pointer
- `bpf_task_storage_get`, `bpf_task_storage_delete` (5.11)
- `bpf_loop` (5.17) — bounded loop helper
- `bpf_ktime_get_tai_ns` (5.18)

**6.x era:**
- `bpf_dynptr_*` family (5.19/6.0)
- `bpf_user_ringbuf_drain` (6.1)

## libbpf API Compatibility

| libbpf API | Notes |
|---|---|
| `bpf_object__open()` | Available since libbpf 0.1 |
| `bpf_object__load()` | Available since libbpf 0.1 |
| Skeleton API (`*__open`, `*__load`, `*__attach`, `*__destroy`) | Available since libbpf 0.2 |
| `ring_buffer__new`, `ring_buffer__poll` | Since libbpf 0.2 (kernel 5.8 required) |
| `bpf_map__set_value_size` | Use before `load()` to resize map |
| CO-RE relocation support | Since libbpf 0.1 |

**Minimum recommended libbpf version: 1.0** (released 2022, stable API guarantees)

## Quick Decision Chart

```
Need output channel?
├── Kernel >= 5.8 → BPF_MAP_TYPE_RINGBUF (preferred)
└── Kernel < 5.8  → BPF_MAP_TYPE_PERF_EVENT_ARRAY

Need function tracing?
├── Kernel >= 5.5, BTF available → fentry/fexit (preferred, typed args)
└── Older → kprobe/kretprobe + BPF_KPROBE macro

Need CO-RE (portable BPF)?
└── Requires kernel >= 5.2 + CONFIG_DEBUG_INFO_BTF=y
    └── Check: ls /sys/kernel/btf/vmlinux

Need BPF LSM?
└── Requires kernel >= 5.7 + CONFIG_BPF_LSM=y
    └── Check: cat /boot/config-$(uname -r) | grep BPF_LSM

Need task-local storage?
└── Requires kernel >= 5.11 (no hash map needed)
```
