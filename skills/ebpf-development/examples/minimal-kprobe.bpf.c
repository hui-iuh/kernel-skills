// SPDX-License-Identifier: GPL-2.0 OR BSD-3-Clause
// Minimal kprobe example: trace vfs_read calls with CO-RE
//
// Compile: clang -O2 -g -target bpf -D__TARGET_ARCH_x86 \
//            -I. -I/usr/include/bpf -c minimal-kprobe.bpf.c -o minimal-kprobe.bpf.o
// Generate vmlinux.h first: bpftool btf dump file /sys/kernel/btf/vmlinux format c > vmlinux.h

#include "vmlinux.h"
#include <bpf/bpf_helpers.h>
#include <bpf/bpf_tracing.h>
#include <bpf/bpf_core_read.h>

// License is required for programs using GPL-only helpers
char LICENSE[] SEC("license") = "Dual BSD/GPL";

// Event structure sent to userspace
struct event {
	u32  pid;
	u32  tgid;
	u64  ts_ns;
	u64  count;
	char comm[TASK_COMM_LEN];
};

// Ring buffer for sending events to userspace (kernel 5.8+)
// Falls back to perf_event_array — see ringbuf-compat.bpf.h
struct {
	__uint(type, BPF_MAP_TYPE_RINGBUF);
	__uint(max_entries, 256 * 1024);  // 256KB, must be power of 2
} events SEC(".maps");

// Per-PID call counter (hash map)
struct {
	__uint(type, BPF_MAP_TYPE_HASH);
	__uint(max_entries, 8192);
	__type(key, u32);
	__type(value, u64);
} call_counts SEC(".maps");

// Read-only config (set from userspace before load)
const volatile u32 target_pid = 0;  // 0 = trace all

// kprobe on vfs_read — fires at function entry
// BPF_KPROBE gives us typed arguments instead of raw pt_regs
SEC("kprobe/vfs_read")
int BPF_KPROBE(kprobe_vfs_read, struct file *file, char __user *buf,
               size_t count, loff_t *pos)
{
	u64 pid_tgid = bpf_get_current_pid_tgid();
	u32 tgid = pid_tgid >> 32;
	u32 tid  = (u32)pid_tgid;

	// Filter to target_pid if set
	if (target_pid && tgid != target_pid)
		return 0;

	// Update per-PID call counter atomically
	u64 *cnt = bpf_map_lookup_elem(&call_counts, &tgid);
	if (cnt) {
		__sync_fetch_and_add(cnt, 1);
	} else {
		u64 one = 1;
		bpf_map_update_elem(&call_counts, &tgid, &one, BPF_NOEXIST);
		cnt = bpf_map_lookup_elem(&call_counts, &tgid);
		if (!cnt)
			return 0;
	}

	// Reserve space in ring buffer
	struct event *e = bpf_ringbuf_reserve(&events, sizeof(*e), 0);
	if (!e)
		return 0;  // ring buffer full — drop event

	e->pid    = tid;
	e->tgid   = tgid;
	e->ts_ns  = bpf_ktime_get_ns();
	e->count  = *cnt;
	bpf_get_current_comm(e->comm, sizeof(e->comm));

	// Submit to userspace (zero flags)
	bpf_ringbuf_submit(e, 0);
	return 0;
}
