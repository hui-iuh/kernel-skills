# BPF Program Types — Complete Reference

## kprobe / kretprobe

**Use case:** Trace any kernel function dynamically. Not stable ABI — function names can change between kernel versions.

```c
// Preferred: BPF_KPROBE macro with typed arguments
SEC("kprobe/vfs_read")
int BPF_KPROBE(trace_vfs_read, struct file *file, char __user *buf, size_t count, loff_t *pos) {
    u32 pid = bpf_get_current_pid_tgid() >> 32;
    bpf_printk("vfs_read: pid=%d count=%zu\n", pid, count);
    return 0;
}

// Return probe with BPF_KRETPROBE macro
SEC("kretprobe/vfs_read")
int BPF_KRETPROBE(trace_vfs_read_ret, ssize_t ret) {
    if (ret < 0)
        bpf_printk("vfs_read failed: %ld\n", ret);
    return 0;
}
```

**Attach (libbpf):**
```c
// Via skeleton auto-attach, or manually:
struct bpf_link *link = bpf_program__attach_kprobe(prog, false, "vfs_read");
```

**Naming:** SEC name must match the kernel function exactly. Use `bpftool prog show` to verify attachment.

---

## fentry / fexit (Kernel 5.5+)

**Use case:** Better alternative to kprobe when BTF is available. Typed arguments, lower overhead, no `pt_regs` needed.

```c
SEC("fentry/vfs_read")
int BPF_PROG(trace_vfs_read_entry, struct file *file, char __user *buf, size_t count, loff_t *pos) {
    // Arguments are properly typed — no BPF_CORE_READ needed
    u64 ino = BPF_CORE_READ(file, f_inode, i_ino);
    bpf_printk("vfs_read: ino=%llu count=%zu\n", ino, count);
    return 0;
}

SEC("fexit/vfs_read")
int BPF_PROG(trace_vfs_read_exit, struct file *file, char __user *buf, size_t count, loff_t *pos, ssize_t ret) {
    // fexit has all entry args PLUS the return value as last arg
    bpf_printk("vfs_read returned: %ld\n", ret);
    return 0;
}
```

**Requirement:** `CONFIG_DEBUG_INFO_BTF=y` must be set.

---

## Tracepoints

**Use case:** Stable ABI tracing points. Preferred over kprobes for subsystem events. Format defined in `/sys/kernel/tracing/events/<subsystem>/<event>/format`.

```c
// List available tracepoints:
// ls /sys/kernel/tracing/events/syscalls/
// cat /sys/kernel/tracing/events/syscalls/sys_enter_openat/format

SEC("tp/syscalls/sys_enter_openat")
int trace_openat(struct trace_event_raw_sys_enter *ctx) {
    // ctx->args[0] is dfd, ctx->args[1] is filename ptr, etc.
    // Field names from the tracepoint format file
    int dfd = ctx->args[0];
    const char *filename = (const char *)ctx->args[1];
    char buf[256];
    bpf_probe_read_user_str(buf, sizeof(buf), filename);
    bpf_printk("openat: dfd=%d file=%s\n", dfd, buf);
    return 0;
}
```

**With BTF-typed tracepoints (5.11+):**
```c
// The struct type comes from vmlinux.h
SEC("tp_btf/sched_switch")
int BPF_PROG(trace_sched_switch, bool preempt, struct task_struct *prev,
             struct task_struct *next) {
    u32 prev_pid = BPF_CORE_READ(prev, pid);
    u32 next_pid = BPF_CORE_READ(next, pid);
    bpf_printk("sched: %d -> %d\n", prev_pid, next_pid);
    return 0;
}
```

---

## XDP (eXpress Data Path)

**Use case:** Highest-performance packet processing at the driver level, before sk_buff allocation.

```c
SEC("xdp")
int xdp_drop_icmp(struct xdp_md *ctx) {
    void *data = (void *)(long)ctx->data;
    void *data_end = (void *)(long)ctx->data_end;

    struct ethhdr *eth = data;
    if ((void *)(eth + 1) > data_end)
        return XDP_PASS;

    if (eth->h_proto != htons(ETH_P_IP))
        return XDP_PASS;

    struct iphdr *ip = (void *)(eth + 1);
    if ((void *)(ip + 1) > data_end)
        return XDP_PASS;

    if (ip->protocol == IPPROTO_ICMP)
        return XDP_DROP;

    return XDP_PASS;
}
```

**Return codes:**
- `XDP_PASS` — pass to normal network stack
- `XDP_DROP` — drop the packet (fast, no allocation)
- `XDP_TX` — transmit back out the same interface
- `XDP_REDIRECT` — redirect to another interface or CPU
- `XDP_ABORTED` — drop with tracepoint for debugging

**Attach modes:**
- **Generic (SKB):** Works everywhere, software path, slower
- **Native:** Driver support required, faster (most modern NICs)
- **Offload:** NIC hardware, fastest (limited NIC support)

```bash
# Attach XDP program
ip link set eth0 xdp obj my_xdp.o sec xdp
# Or with explicit mode:
ip link set eth0 xdpgeneric obj my_xdp.o sec xdp
```

---

## TC (Traffic Control)

**Use case:** Packet processing after XDP, both ingress and egress. Access to full `sk_buff`.

```c
#include <linux/pkt_cls.h>

SEC("tc")
int tc_ingress(struct __sk_buff *skb) {
    // Access packet data
    void *data = (void *)(long)skb->data;
    void *data_end = (void *)(long)skb->data_end;

    // Modify packet metadata
    skb->mark = 42;

    return TC_ACT_OK;  // pass to next classifier
}
```

**Return codes:**
- `TC_ACT_OK` — accept and pass
- `TC_ACT_SHOT` — drop
- `TC_ACT_UNSPEC` — use default action
- `TC_ACT_REDIRECT` — redirect

**Attach:**
```bash
tc qdisc add dev eth0 clsact
tc filter add dev eth0 ingress bpf obj my_tc.o sec tc direct-action
tc filter add dev eth0 egress bpf obj my_tc.o sec tc direct-action
```

---

## LSM (Linux Security Module)

**Use case:** Security policy enforcement via BPF. Can allow or deny operations.

**Requirements:** Kernel 5.7+, `CONFIG_BPF_LSM=y`, add `bpf` to `CONFIG_LSM` list.

```c
SEC("lsm/file_open")
int BPF_PROG(lsm_file_open, struct file *file) {
    // Return 0 to allow, negative errno to deny
    struct inode *inode = BPF_CORE_READ(file, f_inode);
    umode_t mode = BPF_CORE_READ(inode, i_mode);

    // Deny execution of setuid files
    if ((mode & S_ISUID) && (mode & S_IXUSR))
        return -EPERM;

    return 0;
}

SEC("lsm/bprm_check_security")
int BPF_PROG(check_exec, struct linux_binprm *bprm) {
    char comm[16];
    bpf_get_current_comm(comm, sizeof(comm));
    // Can deny based on process name, cgroup, etc.
    return 0;
}
```

**Available hooks:** All `security_*` kernel functions become `lsm/<hook>` programs. See `security/security.c` for the full list.

---

## Cgroup Programs

**Use case:** Per-cgroup networking, socket, and sysctl policy.

```c
// Block connections from a specific cgroup
SEC("cgroup_skb/egress")
int cgroup_egress(struct __sk_buff *skb) {
    // skb->family, skb->remote_port, etc. available
    if (skb->remote_port == htons(8080))
        return 0;  // block
    return 1;  // allow
}

// Override socket address
SEC("cgroup/connect4")
int connect4(struct bpf_sock_addr *ctx) {
    // Redirect connections to localhost:8080 to a proxy
    if (ctx->user_port == htons(80)) {
        ctx->user_ip4 = htonl(0x7f000001);  // 127.0.0.1
        ctx->user_port = htons(8080);
    }
    return 1;
}
```

**Attach:**
```c
bpf_program__attach_cgroup(prog, cgroup_fd);
```

---

## Uprobe / USDT

**Use case:** Trace userspace functions or application-defined tracing points.

```c
// Uprobe on userspace function
SEC("uprobe//usr/bin/bash:readline")
int trace_readline(struct pt_regs *ctx) {
    char buf[128];
    void *ptr = (void *)PT_REGS_RC(ctx);  // return value (for uretprobe)
    bpf_probe_read_user_str(buf, sizeof(buf), ptr);
    bpf_printk("readline: %s\n", buf);
    return 0;
}

// USDT probe
SEC("usdt//usr/lib/python3.11/libpython3.11.so.1.0:python:function__entry")
int trace_python_entry(struct pt_regs *ctx) {
    // USDT arguments via PT_REGS_PARM*
    return 0;
}
```

---

## Socket Filter

**Use case:** Classic BPF socket filtering. Mostly superseded by other program types.

```c
SEC("socket")
int socket_filter(struct __sk_buff *skb) {
    // Return 0 to drop, or the number of bytes to pass through
    if (skb->protocol == htons(ETH_P_IP))
        return skb->len;  // pass IP packets
    return 0;  // drop others
}
```

Attach via `setsockopt(fd, SOL_SOCKET, SO_ATTACH_BPF, &prog_fd, sizeof(prog_fd))`.

---

## Struct Ops (Kernel 5.6+)

**Use case:** Replace kernel struct function pointers with BPF implementations. Used for custom congestion control, `sched_ext`, etc.

```c
// Custom TCP congestion control
SEC("struct_ops/tcp_init")
void BPF_PROG(my_tcp_init, struct sock *sk) { ... }

SEC("struct_ops/tcp_cong_avoid")
void BPF_PROG(my_cong_avoid, struct sock *sk, u32 ack, u32 acked) { ... }

SEC(".struct_ops")
struct tcp_congestion_ops my_cc = {
    .init = (void *)my_tcp_init,
    .cong_avoid = (void *)my_cong_avoid,
    .name = "my_cc",
};
```
