# Kernel Source Tree Layout

The Linux kernel source tree follows a consistent organizational scheme. Understanding it allows you to navigate directly to relevant code rather than searching blindly. This document covers each major top-level directory, common navigation patterns, and tools for cross-referencing.

---

## Top-Level Directory Overview

```
linux/
├── arch/           Architecture-specific code
├── block/          Block layer (I/O scheduler, request queue)
├── certs/          Kernel signing certificates
├── crypto/         Cryptographic API implementations
├── Documentation/  Kernel documentation (RST format)
├── drivers/        Device drivers
├── fs/             Virtual File System + individual filesystems
├── include/        Headers (kernel-internal and uapi)
├── init/           Early boot code (main.c, initramfs)
├── io_uring/       io_uring subsystem
├── ipc/            IPC: System V shmem, semaphores, message queues
├── kernel/         Core kernel subsystems
├── lib/            Generic library routines (string, sort, etc.)
├── mm/             Memory management
├── net/            Networking stack
├── samples/        Sample code (BPF, etc.)
├── scripts/        Build tools, code analysis scripts
├── security/       LSM framework + SELinux, AppArmor, etc.
├── sound/          ALSA audio
├── tools/          Userspace tools (perf, bpf, etc.)
└── usr/            initramfs build
```

---

## `arch/` — Architecture-Specific Code

```
arch/
├── x86/
│   ├── boot/           Early boot, decompression
│   ├── entry/          Syscall entry, interrupt vectors
│   │   └── syscalls/   syscall_64.tbl, syscall_32.tbl
│   ├── include/asm/    x86-specific headers (pgtable.h, uaccess.h, etc.)
│   ├── kernel/         CPU setup, SMP, exceptions, ptrace
│   ├── mm/             x86 page tables, TLB, KASLR
│   └── net/            Checksum acceleration
├── arm64/
│   ├── include/asm/
│   ├── kernel/         Entry, SMP, cpufeature
│   └── mm/
├── riscv/
├── mips/
└── powerpc/
```

Each architecture provides:
- `asm/pgtable.h` — page table structure and manipulation
- `asm/uaccess.h` — `copy_from_user`/`copy_to_user` implementation
- `asm/atomic.h` — atomic operations
- `asm/io.h` — I/O port and MMIO access (`inb`/`outb`, `readl`/`writel`)
- `asm/irqflags.h` — `local_irq_save`/`local_irq_restore`

The `include/asm-generic/` directory provides fallback implementations that architectures can use or override.

---

## `kernel/` — Core Kernel Subsystems

```
kernel/
├── sched/
│   ├── core.c          Main scheduler: context_switch, schedule()
│   ├── fair.c          CFS (Completely Fair Scheduler)
│   ├── rt.c            Real-time scheduler (SCHED_FIFO/SCHED_RR)
│   ├── deadline.c      EDF scheduler (SCHED_DEADLINE)
│   └── wait.c          Wait queues
├── time/
│   ├── timekeeping.c   Wall clock, monotonic clock
│   ├── hrtimer.c       High-resolution timers
│   └── timer.c         Low-resolution (jiffies) timers
├── irq/
│   ├── manage.c        request_irq, free_irq
│   └── chip.c          irq_chip abstraction
├── locking/
│   ├── mutex.c         Sleeping mutex
│   ├── spinlock.c      Spinlock debug wrapper
│   ├── rwsem.c         Reader-writer semaphores
│   └── lockdep.c       Lock dependency validator
├── printk/
│   └── printk.c        pr_info, dev_err, ring buffer
├── bpf/
│   ├── core.c          BPF interpreter
│   ├── verifier.c      BPF verifier
│   └── syscall.c       bpf(2) syscall
├── cgroup/
│   └── cgroup.c        Control group core
├── fork.c              Process creation (fork, clone, vfork)
├── exit.c              Process termination
├── signal.c            Signal delivery
├── ptrace.c            ptrace syscall
├── sys.c               Miscellaneous syscalls
└── module.c            Loadable kernel module loading
```

---

## `mm/` — Memory Management

```
mm/
├── page_alloc.c        Buddy allocator: alloc_pages, free_pages
├── slub.c              SLUB slab allocator: kmalloc, kfree, kmem_cache_*
├── vmalloc.c           Non-contiguous virtual memory: vmalloc, vfree
├── mmap.c              Virtual memory areas: mmap, munmap, brk
├── memory.c            Page fault handler: handle_mm_fault
├── swap.c              Page reclaim, LRU lists
├── vmscan.c            kswapd, direct reclaim
├── oom_kill.c          Out-of-memory killer
├── huge_memory.c       Transparent Huge Pages (THP)
├── hugetlb.c           HugeTLB pages
├── memcontrol.c        Memory cgroup (cgroup v1 and v2)
├── rmap.c              Reverse mapping (physical page → VMAs)
├── migrate.c           Page migration (NUMA balancing, compaction)
├── compaction.c        Memory compaction
├── gup.c               get_user_pages, pin_user_pages
└── util.c              Misc utilities
```

Key concepts to navigate:
- **Buddy allocator** (`page_alloc.c`): physical page allocation by order (2^n pages)
- **Slab allocator** (`slub.c`): object caching, `kmalloc` backed by caches
- **VMA** (Virtual Memory Area): `struct vm_area_struct` in `include/linux/mm_types.h`
- **Page table walkers**: `mm/pagewalk.c` for traversing page tables

---

## `fs/` — Virtual File System and Filesystems

```
fs/
├── namei.c             Path resolution: lookup, open, mkdir, unlink
├── dcache.c            Dentry cache: d_lookup, d_add, dput
├── inode.c             Inode lifecycle: iget, iput, evict_inode
├── file.c              File operations: vfs_read, vfs_write, fget
├── open.c              do_sys_open, sys_close
├── read_write.c        read/write/pread/pwrite dispatch
├── pipe.c              Anonymous pipes
├── select.c            select/poll/epoll
├── eventpoll.c         epoll implementation
├── ioctl.c             ioctl dispatch
├── aio.c               POSIX AIO
├── attr.c              chmod, chown, utimes
├── buffer.c            Buffer heads (block I/O)
├── bio.c               Block I/O structure (block layer interface)
├── xattr.c             Extended attributes
├── proc/               procfs
├── sysfs/              sysfs
├── debugfs/            debugfs
├── devpts/             /dev/pts
├── ext4/               ext4 filesystem
│   ├── super.c         Superblock operations, mount
│   ├── inode.c         Inode operations
│   └── dir.c           Directory operations
├── xfs/
├── btrfs/
├── nfs/
├── ceph/
└── overlayfs/
```

The VFS defines abstract interfaces (`struct file_operations`, `struct inode_operations`, `struct super_operations`) that each filesystem implements. Start with `include/linux/fs.h` for the interface definitions.

---

## `net/` — Networking Stack

```
net/
├── core/
│   ├── sock.c          Socket creation, sk_alloc, sock_common_*
│   ├── skbuff.c        Socket buffer (skb): alloc_skb, skb_clone, kfree_skb
│   ├── dev.c           net_device: register_netdev, netif_rx, dev_queue_xmit
│   ├── net_namespace.c Network namespaces
│   ├── filter.c        Classic BPF socket filters
│   └── rtnetlink.c     netlink rtnetlink interface
├── ipv4/
│   ├── ip_input.c      IP receive: ip_rcv, ip_local_deliver
│   ├── ip_output.c     IP transmit: ip_queue_xmit, ip_send_skb
│   ├── tcp_input.c     TCP receive: tcp_v4_rcv, tcp_rcv_established
│   ├── tcp_output.c    TCP transmit: tcp_write_xmit
│   ├── tcp.c           TCP socket operations
│   ├── udp.c           UDP
│   ├── icmp.c          ICMP
│   └── route.c         IPv4 routing table
├── ipv6/
│   ├── ip6_input.c
│   ├── ip6_output.c
│   └── tcp_ipv6.c
├── netfilter/          Netfilter/iptables hooks
├── sched/              Traffic control (tc)
├── packet/             AF_PACKET (raw sockets, tcpdump)
├── unix/               AF_UNIX domain sockets
├── netlink/            Netlink socket family
├── bridge/             Ethernet bridging
└── bpf/                BPF-related networking (XDP helpers, etc.)
```

Key data structures (defined in `include/linux/`):
- `struct sk_buff` (`skbuff.h`) — the network packet buffer
- `struct net_device` (`netdevice.h`) — network interface
- `struct sock` (`sock.h`) — generic socket
- `struct tcp_sock` (`tcp.h`) — TCP-specific socket state

Packet receive path (simplified): `NIC IRQ → NAPI poll → netif_receive_skb → ip_rcv → tcp_v4_rcv → socket receive queue → userspace read()`

---

## `drivers/` — Device Drivers

```
drivers/
├── net/
│   ├── ethernet/
│   │   ├── intel/      e1000e, igb, ixgbe, ice
│   │   ├── mellanox/   mlx4, mlx5
│   │   └── realtek/    r8169
│   └── virtio_net.c    VirtIO network driver
├── block/
│   ├── virtio_blk.c
│   └── nbd.c           Network block device
├── nvme/               NVMe storage
├── pci/                PCI bus driver
├── usb/                USB host and gadget
├── i2c/                I2C bus
├── spi/                SPI bus
├── gpio/               GPIO controller drivers
├── iommu/              IOMMU drivers (Intel VT-d, AMD-Vi)
├── vhost/              vhost kernel virtio backend
└── gpu/
    └── drm/            Direct Rendering Manager
```

Most device drivers follow the same skeleton:
1. Define a `struct platform_driver` or `struct pci_driver` with `.probe` and `.remove`
2. Implement probe: claim resources (`request_irq`, `ioremap`, `dma_alloc_coherent`)
3. Implement operations (read, write, ioctl, interrupt handler)
4. Implement remove: reverse of probe

---

## `include/` — Headers

```
include/
├── linux/              Kernel-internal API headers
│   ├── list.h          Linked list primitives
│   ├── slab.h          kmalloc/kfree
│   ├── fs.h            VFS interfaces (huge file)
│   ├── net.h           struct net (network namespace)
│   ├── skbuff.h        struct sk_buff
│   ├── mm.h            Memory management types
│   ├── sched.h         struct task_struct
│   ├── mutex.h         struct mutex
│   ├── spinlock.h      spinlock_t
│   ├── atomic.h        atomic_t operations
│   ├── bitops.h        Bit manipulation
│   ├── kernel.h        Core macros (min, max, ARRAY_SIZE, etc.)
│   ├── bug.h           BUG_ON, WARN_ON
│   └── compiler.h      __user, __iomem, likely, unlikely
├── uapi/linux/         User-visible API (exported to userspace)
│   ├── if.h            Network interface flags (IFF_UP, etc.)
│   ├── if_ether.h      ETH_P_* protocol numbers
│   ├── bpf.h           BPF syscall interface
│   ├── perf_event.h    perf_event_open(2) interface
│   └── io_uring.h      io_uring interface
└── asm-generic/        Generic arch header fallbacks
```

**Rule:** Code in `include/uapi/` must be usable from userspace — no kernel-only types, no kernel headers. The `uapi/` headers are installed alongside the kernel for userspace programs to include.

---

## `tools/` — Userspace Tools

```
tools/
├── perf/               perf profiler (large, self-contained)
├── bpf/
│   └── bpftool/        BPF object inspection and management
├── testing/
│   └── selftests/      Kernel self-tests run under `make kselftest`
│       ├── bpf/        BPF selftests (extensive)
│       ├── mm/         Memory management tests
│       └── net/        Networking tests
└── lib/                Shared userspace libraries for tools
```

---

## `scripts/` — Build and Analysis Scripts

```
scripts/
├── checkpatch.pl       Code style checker (run before submitting patches)
├── get_maintainer.pl   Find maintainers for a file/patch
├── cscope.sh           Generate cscope database
├── bloat-o-meter       Compare kernel symbol sizes between builds
├── faddr2line          Convert function+offset to source line (for oopses)
├── decode_stacktrace.sh Decode an oops stack trace with symbol names
├── stackdelta          Compare stack frame sizes between builds
├── recordmcount.pl     Record mcount call sites for ftrace
└── Makefile.*          Build system fragments
```

Useful commands:
```sh
# Check patch for style issues before submitting
scripts/checkpatch.pl --strict my.patch

# Find who to CC on a patch
scripts/get_maintainer.pl --nogit my.patch

# Decode a kernel oops (pass vmlinux and the oops text)
scripts/decode_stacktrace.sh vmlinux < oops.txt

# Resolve a function+offset from an oops
scripts/faddr2line vmlinux tcp_write_xmit+0x123
```

---

## Tracing a Syscall to Its Implementation

Starting from a syscall number, find the implementation:

### Step 1: Find the syscall table entry

```
arch/x86/entry/syscalls/syscall_64.tbl
```

Format: `number  abi  name  entry_point`

```
1   common  write   sys_write
```

### Step 2: Find the `SYSCALL_DEFINE` macro

```sh
grep -r "SYSCALL_DEFINE.*\bwrite\b" fs/
# → fs/read_write.c: SYSCALL_DEFINE3(write, unsigned int, fd, ...)
```

`SYSCALL_DEFINE3(write, ...)` expands to `asmlinkage long sys_write(...)` plus tracing and syscall metadata infrastructure.

### Step 3: Read the implementation

```c
/* fs/read_write.c */
SYSCALL_DEFINE3(write, unsigned int, fd, const char __user *, buf, size_t, count)
{
    return ksys_write(fd, buf, count);
}
```

### For a graphical view, use Elixir

**[elixir.bootlin.com](https://elixir.bootlin.com)** — select the kernel version, search for a symbol, and see all definitions and references hyperlinked across the tree.

---

## Git Navigation

```sh
# Full change history of a file, following renames
git log --follow -p -- net/ipv4/tcp_input.c

# Who changed a specific function
git log -S 'tcp_rcv_established' --all

# Changes to a file between two releases
git log v6.6..v6.8 -- mm/slub.c

# Blame a specific line range
git blame -L 1200,1250 mm/slub.c

# Find the commit that introduced a line
git log -p --all -S 'rcu_dereference_protected' -- include/linux/rcupdate.h

# Binary search for a regression
git bisect start
git bisect bad HEAD
git bisect good v6.1
# (build, test, then git bisect good/bad until root cause is found)
```
