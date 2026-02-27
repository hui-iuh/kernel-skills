# /ebpf-new

Scaffold a complete eBPF program with userspace loader.

## Usage

```
/ebpf-new <program type> <what to trace/filter/measure>
```

## Examples

```
/ebpf-new kprobe trace open syscalls by pid and comm
/ebpf-new tracepoint measure tcp retransmit latency
/ebpf-new xdp drop packets from specific IP
/ebpf-new fentry trace vfs_read with file path
/ebpf-new lsm deny exec of setuid binaries
```

## What This Command Produces

A complete, compilable eBPF program consisting of:

1. **`<name>.bpf.c`** — The BPF program (CO-RE based, uses `vmlinux.h`)
2. **`<name>.c`** — The userspace loader (libbpf skeleton API)
3. **`Makefile`** — Build system that handles vmlinux.h generation and skeleton

## Instructions for Claude

When the user invokes `/ebpf-new <program type> <description>`:

1. **Clarify the target kernel version** if not stated. Default to 5.15+ (LTS).

2. **Choose the right program type and SEC() annotation**:
   - For function tracing: prefer `fentry`/`fexit` on 5.5+ (typed args, no pt_regs)
   - For kprobes: use `BPF_KPROBE` macro (never raw pt_regs)
   - For syscalls: use `tp/syscalls/sys_enter_<name>` (stable ABI)
   - For packets: XDP for ingress-only fast path, TC for egress or both
   - For security: LSM hooks

3. **Always use CO-RE**:
   - Include only: `vmlinux.h`, `bpf/bpf_helpers.h`, `bpf/bpf_core_read.h`, `bpf/bpf_tracing.h`
   - Never include kernel headers (`<linux/*.h>`) alongside `vmlinux.h`
   - Use `BPF_CORE_READ()` for kernel struct fields (never direct dereference)

4. **Choose the right output channel**:
   - For kernel 5.8+: use `BPF_MAP_TYPE_RINGBUF` (preferred)
   - For compatibility: use `BPF_MAP_TYPE_PERF_EVENT_ARRAY`

5. **Verify correctness**:
   - All map lookups check for NULL before use
   - Stack usage stays under 512 bytes (use per-CPU array for large structs)
   - All code paths return a value
   - Loops are bounded
   - Userspace reads match BPF map access patterns

6. **Produce the full Makefile**:
   - Generate vmlinux.h target
   - BPF compilation with correct clang flags
   - Skeleton generation
   - Userspace compilation with `-lbpf -lelf -lz`

## Output Format

Produce three code blocks, each with a filename header:

```
### <name>.bpf.c

```c
// Full BPF program
```

### <name>.c

```c
// Full userspace loader
```

### Makefile

```makefile
# Full Makefile
```

### Quick Start

```bash
# Commands to build and run
make
sudo ./<name>
```

### Requirements
- Kernel: >= X.Y (for <feature>)
- libbpf >= 1.0
- clang >= 14
```

## Quality Standards

The generated code must:
- Compile with `make` without errors or warnings
- Produce correct output (not just compile)
- Handle errors gracefully (null checks, libbpf error checking)
- Clean up resources properly (ring_buffer__free, __destroy)
- Use modern APIs (no deprecated functions)
- Work on x86_64 and arm64 (use `__TARGET_ARCH_$(ARCH)`)
