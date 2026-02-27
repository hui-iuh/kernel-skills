# bpftool Command Reference

## Installation

```bash
# Debian/Ubuntu — install the version matching your running kernel
apt install linux-tools-$(uname -r) linux-tools-common

# Fedora/RHEL
dnf install bpftool

# Build from kernel source (guarantees it matches your kernel version)
cd /path/to/linux-source
make -C tools/bpf/bpftool
sudo cp tools/bpf/bpftool/bpftool /usr/local/bin/

# Verify installation
bpftool version
```

`bpftool` requires `CAP_SYS_ADMIN` (or a fully privileged root). On kernels with `CONFIG_SECURITY_UNPRIVILEGED_BPF_DISABLED`, unprivileged users cannot use the BPF syscall at all. Most `bpftool` operations require root.

---

## Program Operations

BPF programs are loaded into the kernel via `bpf(BPF_PROG_LOAD, ...)`. Each loaded program gets a numeric ID that persists until the last file descriptor referencing it is closed (or the owning process exits, unless the program is pinned).

### Listing and inspecting programs

```bash
# List all currently loaded BPF programs
bpftool prog list
# Output: id, type, name, tag (hash), gpl_compatible, loaded_at, uid, bytes_xlated, jited, bytes_jited, map_ids

# More verbose output (shows BTF ID, run stats if available)
bpftool prog list -f json | python3 -m json.tool

# Show details for a specific program by ID
bpftool prog show id 42

# Show program by pinned path
bpftool prog show pinned /sys/fs/bpf/my_prog
```

### Disassembling programs

```bash
# Show the BPF bytecode (verified, post-optimization instructions)
# This is what the verifier accepted, not the raw object file
bpftool prog dump xlated id 42

# Show with lnum (line numbers from BTF source info) and opcodes
bpftool prog dump xlated id 42 linum opcodes

# Show the JIT-compiled native machine code
# Requires CONFIG_BPF_JIT=y and the JIT to be enabled
bpftool prog dump jited id 42

# Dump with disassembly annotations
bpftool prog dump jited id 42 opcodes
```

### Loading and pinning programs

Pinning creates a file in the BPF virtual filesystem (`/sys/fs/bpf/`). A pinned program or map persists even after the loading process exits, as long as the pin file exists.

```bash
# Load a BPF object file and pin all programs into /sys/fs/bpf/
# (uses the section name to determine attach type)
bpftool prog load my.bpf.o /sys/fs/bpf/my_prog

# Load with map pinning (reuse existing pinned maps if types match)
bpftool prog load my.bpf.o /sys/fs/bpf/my_prog \
    map name my_map pinned /sys/fs/bpf/existing_map

# Pin an already-loaded program by ID
bpftool prog pin id 42 /sys/fs/bpf/my_prog

# Remove a pin (does not unload the program if other FDs exist)
rm /sys/fs/bpf/my_prog
```

### Verifier log

The verifier log for the most recently loaded program (by any process) is available via:

```bash
# Show verifier log (requires elevated privileges on some kernels)
bpftool prog trace log

# More useful: set log level when loading in your application:
# struct bpf_object_open_opts opts = { .kernel_log_level = 2 };
# Or via libbpf's LIBBPF_LOG environment variable
```

For verifier errors during development, use `libbpf`'s built-in logging or set `BPF_LOG_LEVEL=2` in the `bpf_prog_load` call.

---

## Map Operations

BPF maps are the primary mechanism for sharing data between BPF programs and userspace, and between multiple BPF programs. Like programs, maps have numeric IDs.

### Listing maps

```bash
# List all maps
bpftool map list
# Shows: id, type, name, flags, key size, value size, max entries, memlock bytes

# Detailed view of one map
bpftool map show id 17
```

### Reading map contents

```bash
# Dump all key-value pairs in a map
bpftool map dump id 17

# For hash maps: lookup a specific key (keys are specified as hex bytes)
# Example: looking up a u32 key with value 1 (little-endian: 01 00 00 00)
bpftool map lookup id 17 key 0x01 0x00 0x00 0x00

# For array maps: lookup index 0
bpftool map lookup id 17 key 0 0 0 0

# Lookup with hex output
bpftool map lookup id 17 key 0x01 0x00 0x00 0x00 -p
```

**Key byte ordering:** Keys are passed as raw bytes in the order `bpftool` receives them. For a `u32` key with value `1` on a little-endian system, the bytes are `01 00 00 00`. For a big-endian system (network byte order), they are `00 00 00 01`. Use `bpftool map dump` first to see how keys appear.

### Modifying maps

```bash
# Update a key-value pair
bpftool map update id 17 key 0x01 0x00 0x00 0x00 value 0x64 0x00 0x00 0x00 0x00 0x00 0x00 0x00

# Delete a key from a hash map
bpftool map delete id 17 key 0x01 0x00 0x00 0x00

# Create a new map (rarely needed; usually created by loading a program)
bpftool map create /sys/fs/bpf/my_map type hash key 4 value 8 entries 1024 name my_map
```

### Pinning maps

```bash
# Pin an existing map to the BPF filesystem
bpftool map pin id 17 /sys/fs/bpf/my_map

# Use a pinned map when loading a program (reuse existing map)
bpftool prog load my.bpf.o /sys/fs/bpf/my_prog \
    map name event_map pinned /sys/fs/bpf/my_map
```

---

## BTF Operations

BTF (BPF Type Format) is a compact binary encoding of type information, similar to DWARF but designed for BPF. The kernel's BTF (`/sys/kernel/btf/vmlinux`) describes all kernel types and is the foundation of CO-RE portability.

### Listing BTF objects

```bash
# List all BTF objects currently loaded in the kernel
bpftool btf list
# Shows: id, size, associated program or map IDs
```

### Dumping BTF

```bash
# Dump kernel BTF in a human-readable format (type definitions)
bpftool btf dump file /sys/kernel/btf/vmlinux

# Generate vmlinux.h — the complete set of kernel type definitions as C headers
# This is what you include in CO-RE BPF programs
bpftool btf dump file /sys/kernel/btf/vmlinux format c > vmlinux.h

# Dump BTF from a loaded program (by ID)
bpftool btf dump id 42

# Dump BTF from a compiled BPF object file
bpftool btf dump file my_program.bpf.o

# Dump BTF from a pinned program
bpftool btf dump pinned /sys/fs/bpf/my_prog

# Look up a specific type in kernel BTF
bpftool btf dump file /sys/kernel/btf/vmlinux | grep -A 10 "struct tcp_sock"
```

`vmlinux.h` is typically 200,000+ lines. Generate it once per kernel version and commit it to your repository, or regenerate it in your build system.

### Verifying BTF availability

```bash
# BTF for the running kernel must exist for CO-RE to work
ls -la /sys/kernel/btf/vmlinux

# Check if a kernel module's BTF is available (kernel 5.11+)
ls /sys/kernel/btf/
# Lists: vmlinux  btrfs  ext4  xfs  ... (modules with BTF)

# Check BTF ID for a specific loaded program
bpftool prog show id 42 | grep btf_id
```

---

## Feature Detection

```bash
# Probe all BPF features supported by the running kernel
# This is the most comprehensive way to check what the kernel can do
bpftool feature probe

# Explicit kernel probe (same as above)
bpftool feature probe kernel

# Check only map types
bpftool feature probe kernel | grep MAP_TYPE

# Check only program types
bpftool feature probe kernel | grep PROG_TYPE

# Check BPF helper availability for a program type
bpftool feature probe kernel prog_type kprobe

# Output as JSON for programmatic use
bpftool feature probe -j | python3 -m json.tool
```

The output of `bpftool feature probe` includes:
- **Map types**: `BPF_MAP_TYPE_HASH`, `BPF_MAP_TYPE_RINGBUF`, `BPF_MAP_TYPE_BLOOM_FILTER`, etc.
- **Program types**: `BPF_PROG_TYPE_KPROBE`, `BPF_PROG_TYPE_XDP`, `BPF_PROG_TYPE_LSM`, etc.
- **Helper functions**: `bpf_ktime_get_ns`, `bpf_ringbuf_reserve`, etc.
- **Misc**: JIT status, bounded loops support, global data support, BTF availability

---

## Skeleton Generation

BPF skeletons are auto-generated C headers that provide a type-safe, idiomatic API for loading and managing BPF programs and maps from userspace. Generate them with `bpftool gen skeleton`:

```bash
# First compile your BPF C source to an object file
clang -target bpf -O2 -g -c my_prog.bpf.c -o my_prog.bpf.o

# Generate the skeleton
bpftool gen skeleton my_prog.bpf.o name my_prog > my_prog.skel.h

# The name argument sets the C symbol prefix.
# "name my_prog" generates:
#   struct my_prog_bpf
#   my_prog_bpf__open()
#   my_prog_bpf__load()
#   my_prog_bpf__attach()
#   my_prog_bpf__destroy()
#   my_prog_bpf__open_and_load()
```

In userspace code:

```c
#include "my_prog.skel.h"

struct my_prog_bpf *skel = my_prog_bpf__open_and_load();
my_prog_bpf__attach(skel);
// Access maps: bpf_map__fd(skel->maps.my_map)
// Access global data: skel->bss->my_counter
my_prog_bpf__destroy(skel);
```

---

## Link Operations

BPF links represent the attachment of a BPF program to a hook point. Unlike earlier attachment methods (where the attachment was tied to a file descriptor), links persist independently and can be managed via the BPF filesystem.

```bash
# List all active BPF links
bpftool link list
# Shows: id, type (tracing, xdp, cgroup, ...), program id, extra info

# Show details of a specific link
bpftool link show id 5

# Pin a link to the BPF filesystem (makes it persist after the owning process exits)
bpftool link pin id 5 /sys/fs/bpf/my_link

# Detach/destroy a link by removing the pin file (if no other FDs reference it)
rm /sys/fs/bpf/my_link
```

---

## Cgroup Operations

BPF programs can be attached to cgroups to enforce policies on all processes within a cgroup (network filtering, resource control, security).

```bash
# List BPF programs attached to a cgroup
bpftool cgroup list /sys/fs/cgroup/
bpftool cgroup list /sys/fs/cgroup/system.slice/

# Tree view of all cgroups and their attached programs
bpftool cgroup tree

# Attach a pinned BPF program to a cgroup
# attach_type options: ingress, egress, sock_create, sock_ops, device,
#                      bind4, bind6, connect4, connect6, sendmsg4, sendmsg6, ...
bpftool cgroup attach /sys/fs/cgroup/ sock_create pinned /sys/fs/bpf/my_prog

# Detach a program from a cgroup
bpftool cgroup detach /sys/fs/cgroup/ sock_create pinned /sys/fs/bpf/my_prog
```

---

## Perf and Tracing Attachments

```bash
# List all BPF programs attached via perf events
# (kprobes, uprobes, tracepoints, perf events attached via bpf_prog_attach)
bpftool perf list

# Output shows: pid, fd, prog_id, type (kprobe, uprobe, tracepoint, raw_tracepoint), and attach point
```

This is useful for auditing: discovering all active BPF tracing programs on a system, including those loaded by other tools like bpftrace, BCC, or custom loaders.

---

## Network (XDP and TC) Operations

```bash
# List BPF programs attached to network interfaces (XDP and TC)
bpftool net list

# List for a specific interface
bpftool net list dev eth0

# Output shows:
#   xdp: programs attached in XDP (driver, generic, or offloaded mode)
#   tc: programs attached to TC ingress/egress hooks
#   flow_dissector: flow dissector programs

# Attach an XDP program to an interface (requires net_admin or root)
bpftool net attach xdp id 42 dev eth0

# Detach XDP from interface
bpftool net detach xdp dev eth0

# For TC, use the 'tc' command instead:
# tc filter add dev eth0 ingress bpf da obj my.bpf.o sec tc
```

---

## Practical Debugging Workflows

### Debugging a BPF program that fails to load

```bash
# 1. Try loading with bpftool and capture verbose output
bpftool -d prog load my.bpf.o /sys/fs/bpf/test 2>&1

# 2. The -d flag enables libbpf debug logging, which shows the verifier log
# on failure.

# 3. Check BTF is embedded in the object file (needed for CO-RE)
bpftool btf dump file my.bpf.o

# 4. Check what program types and helpers are available
bpftool feature probe kernel prog_type kprobe
```

### Inspecting a running program's behavior

```bash
# 1. Find the program
bpftool prog list | grep my_prog

# 2. Look at what maps it uses
bpftool prog show id 42    # shows map_ids list

# 3. Dump the maps to see what data the program has collected
bpftool map dump id 55

# 4. Compare the bytecode with what you expected
bpftool prog dump xlated id 42 linum

# 5. Check if it's JIT compiled (it should be)
bpftool prog show id 42 | grep jited
```

### Auditing BPF usage on a system

```bash
# Complete snapshot of all BPF objects
bpftool prog list
bpftool map list
bpftool link list
bpftool cgroup tree
bpftool net list
bpftool perf list

# Which processes have open BPF FDs?
for pid in /proc/[0-9]*/fd; do
    ls -la $pid 2>/dev/null | grep bpf
done
```
