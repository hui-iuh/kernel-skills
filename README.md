# kernel-skills

A Claude Code plugin for Linux kernel and eBPF development. Provides accurate kernel internals knowledge, modern eBPF/CO-RE patterns, debugging workflows, and patch submission guidance — auto-loaded based on what you're working on.

## The problem this solves

Claude's training data for Linux kernel development is stale and inconsistent. Without help, it:

- Uses `task->state` on kernels that renamed it to `task->__state` (5.14)
- Mixes CO-RE headers (`vmlinux.h`) with kernel headers (`<linux/*.h>`)
- Writes kprobes with raw `pt_regs` access instead of `BPF_KPROBE`
- Recommends `perf_event_array` when `ringbuf` is available and better
- Confuses `task->pid` (thread ID) with `task->tgid` (POSIX PID)
- Sends patches to the wrong mailing list or skips `get_maintainer.pl`

This plugin injects the right knowledge at the right time.

## Installation

```bash
# 1. Clone or place the plugin directory somewhere permanent
git clone <repo> ~/.claude/plugins/kernel-skills
# or just leave it where it is

# 2. Enable in ~/.claude/settings.json
{
  "enabledPlugins": {
    "kernel-skills": true
  }
}
```

## What's inside

### Skills — auto-loaded based on context

Skills load automatically when Claude detects relevant keywords in the conversation. No manual invocation needed.

| Skill | Loads when you... | Covers |
|---|---|---|
| `ebpf-development` | Open a `.bpf.c` file, mention `kprobe`/`libbpf`/`verifier`/`BPF_MAP_TYPE_*` | CO-RE model, program types → context types, map declarations, ringbuf vs perf_event_array, skeleton lifecycle, top 5 verifier errors |
| `kernel-internals` | Mention `task_struct`, `GFP_KERNEL`, `rcu_read_lock`, `kmalloc` | Type aliases, `pid` vs `tgid` gotcha, `container_of`, GFP flags decision tree, `kmalloc` vs `vmalloc`, RCU model, locking summary |
| `kernel-source-navigation` | Ask "what does this macro do", read kernel source | Sparse annotations (`__user`, `__iomem`, `__rcu`), `READ_ONCE`/`WRITE_ONCE`, `IS_ERR`/`PTR_ERR`, subsystem layout, linked list patterns |
| `kernel-debugging` | Mention `ftrace`, `oops`, `perf record`, crash/hang | Decision tree (which tool for which problem), ftrace quickstart, dynamic debug, oops decoding, KASAN/lockdep |
| `kernel-experiments` | Mention `qemu`, `insmod`, `bpftool`, module development | QEMU setup, out-of-tree module Makefile, bpftool reference, bpftrace one-liners |
| `kernel-community` | Mention `lkml`, `checkpatch`, `Reviewed-by`, `bpf-next` | Maintainer trees, mailing lists, `get_maintainer.pl`, patch format, cover letters, review tags, LKML etiquette |

### Commands — slash commands you invoke

```
/kernel-explain <concept or function>
```
Explains a kernel concept in depth: what it is, when to use it, how it works, code example, version history, common mistakes. Works well for: `rcu_read_lock`, `container_of`, `GFP_ATOMIC`, `mmap_lock`.

---

```
/ebpf-new <program type> <description>
```
Scaffolds a complete eBPF program: `.bpf.c` + userspace loader + `Makefile`. Uses CO-RE (`vmlinux.h` + libbpf skeleton). Chooses the right program type, output channel (ringbuf/perf_event_array), and BPF map types for the task.

```
/ebpf-new kprobe trace open calls
/ebpf-new tracepoint measure tcp retransmit latency
/ebpf-new xdp drop packets from specific source IP
/ebpf-new fentry trace vfs_read with file path and size
```

---

```
/ebpf-debug
```
Reads open `.bpf.c` files, identifies BPF verifier errors in the conversation, explains exactly what the verifier cannot prove, and provides a targeted fix.

---

```
/kernel-find <symbol>
```
Looks up a kernel function, struct, or macro. Provides definition location, signature, calling context, key callers/callees, and version notes. Fetches from Elixir Cross Reference when possible.

---

```
/kernel-experiment <what to measure>
```
Plans and provides ready-to-run commands for a kernel tracing experiment. Selects the right tool (bpftrace one-liner, ftrace, perf, or full BPF program) and explains how to interpret the output.

```
/kernel-experiment measure scheduler wakeup latency
/kernel-experiment find which processes are doing the most disk writes
/kernel-experiment trace memory allocation failures
```

---

```
/kernel-review
```
Reviews open kernel C or BPF files as a maintainer would: correctness, locking, memory safety, error paths, style, and BPF verifier concerns. Classifies issues as Critical / High / Medium / Low / Style.

---

```
/kernel-patch
```
Prepares code changes for LKML submission: checks commit message format, generates `Fixes:` tags, runs through the checkpatch checklist, identifies the right mailing list and git tree, and produces the `git format-patch` + `git send-email` commands.

### Agents — spawned for focused tasks

| Agent | Spawned by | Role |
|---|---|---|
| `ebpf-engineer` | `/ebpf-new` | Writes complete CO-RE BPF programs end-to-end with full verifier-safe code |
| `kernel-debugger` | `/kernel-experiment` | Systematic diagnosis: classifies the problem, selects the tool, analyzes evidence, proposes root cause |
| `kernel-reviewer` | `/kernel-review` | Reviews against kernel coding style, locking rules, memory safety, BPF verifier constraints |
| `kernel-patch-author` | `/kernel-patch` | Formats patches for LKML: commit messages, cover letters, Cc lists, checkpatch |

## Reference material

The skills include deep reference files — readable standalone, also pulled in by Claude automatically.

```
skills/
├── ebpf-development/
│   ├── references/
│   │   ├── bpf-version-compat.md      BPF map/prog types and features by kernel version
│   │   ├── program-types.md           All program types with SEC() and context type
│   │   ├── map-types.md               All map types with use cases and examples
│   │   ├── verifier-constraints.md    Verifier rules, limits, top errors + fixes
│   │   ├── co-re-btf.md               CO-RE and BTF deep dive
│   │   ├── helpers-reference.md       All BPF helper functions
│   │   └── libbpf-api.md              libbpf API and skeleton lifecycle
│   └── examples/
│       ├── minimal-kprobe.bpf.c       Working CO-RE kprobe program
│       ├── minimal-kprobe.c           Corresponding libbpf userspace loader
│       └── ringbuf-compat.bpf.h       Ringbuf/perf_event_array compatibility shim
│
├── kernel-internals/
│   └── references/
│       ├── version-compat.md          API changes by kernel version (task->__state, mmap_lock, etc.)
│       ├── locking.md                 All locking primitives, lockdep, anti-patterns
│       ├── rcu.md                     Full RCU tutorial: readers, writers, grace periods, SRCU
│       ├── memory-management.md       Page allocator, slab, vmalloc, GFP flags deep dive
│       ├── scheduler.md               CFS, task states, wait queues, workqueues
│       ├── vfs.md                     super_block, inode, dentry, file, address_space
│       └── networking.md              sk_buff, socket, TCP receive path, netfilter
│
├── kernel-source-navigation/
│   └── references/
│       ├── sparse-annotations.md      __user, __iomem, __rcu, __percpu, __must_check, __init
│       ├── kernel-macros.md           container_of, BUILD_BUG_ON, likely/unlikely, READ_ONCE
│       ├── subsystem-layout.md        Where things live in the source tree
│       └── linked-list-patterns.md    list_head, hlist, llist, RCU lists
│
├── kernel-debugging/
│   └── references/
│       ├── ftrace-guide.md            All tracers, trace-cmd, kprobe events, filtering
│       ├── perf-guide.md              perf stat/record/report, flamegraphs, perf probe
│       ├── dynamic-debug.md           dyndbg control, flags, module/file/function targeting
│       └── crash-analysis.md         Oops anatomy, KASAN, kmemleak, lockdep, crash utility
│
├── kernel-experiments/
│   ├── references/
│   │   ├── qemu-setup.md              QEMU VM for kernel testing, rootfs, 9P sharing
│   │   ├── module-development.md      Out-of-tree module Makefile, params, exports
│   │   └── bpftool-guide.md           All bpftool subcommands with examples
│   └── scripts/
│       ├── qemu-boot.sh               Boot a kernel in QEMU (KVM auto-detect, 9P share)
│       ├── build-module.sh            Build a .ko against any kernel tree
│       └── load-module.sh             insmod with live dmesg capture
│
└── kernel-community/
    └── references/
        ├── patch-format.md            git format-patch, cover letters, Fixes: tags
        ├── lkml-etiquette.md          Inline replies, b4 tool, responding to review
        ├── review-tags.md             Signed-off-by, Reviewed-by, Acked-by, Fixes:, stable
        ├── maintainer-workflow.md     Tree hierarchy, merge window, linux-next, patchwork
        └── subsystem-rules.md         BPF, net, mm, fs — per-subsystem requirements
```

## Key design principles

**Version-first.** Every skill with version-sensitive APIs asks for or assumes a kernel version before giving advice. Default target: LTS kernels (5.15, 6.1, 6.6).

**CO-RE only.** eBPF guidance always uses `vmlinux.h` + `bpf_helpers.h`. Never mixes kernel headers with CO-RE headers. Always uses `BPF_CORE_READ` for kernel struct fields.

**Right tool for the context.** `fentry`/`fexit` over kprobes when BTF is available. `ringbuf` over `perf_event_array` on 5.8+. `BPF_KPROBE` macro over raw `pt_regs`. `mutex` in process context, `spinlock` in interrupt context.

**No invented APIs.** Reference files document real kernel APIs with accurate version annotations. The `version-compat.md` files exist specifically to prevent mixing APIs from different kernel versions.
