/* SPDX-License-Identifier: GPL-2.0 OR BSD-3-Clause
 *
 * ringbuf-compat.bpf.h — Compatibility shim for BPF output channels
 *
 * Selects BPF_MAP_TYPE_RINGBUF on kernel >= 5.8 (preferred),
 * falling back to BPF_MAP_TYPE_PERF_EVENT_ARRAY on older kernels.
 *
 * Usage:
 *   #include "ringbuf-compat.bpf.h"
 *
 *   // Declare your event output map using DECLARE_OUTPUT_MAP:
 *   DECLARE_OUTPUT_MAP(events, 256 * 1024);  // 256KB for ringbuf
 *
 *   // Send an event:
 *   struct my_event e = { ... };
 *   OUTPUT_EVENT(ctx, &events, &e, sizeof(e));
 *
 * In userspace, check USES_RINGBUF to decide which API to use:
 *   #ifdef USES_RINGBUF → use ring_buffer__new()
 *   #else              → use perf_buffer__new()
 */

#ifndef __RINGBUF_COMPAT_BPF_H
#define __RINGBUF_COMPAT_BPF_H

#include "vmlinux.h"
#include <bpf/bpf_helpers.h>
#include <bpf/bpf_core_read.h>

/* Detect kernel version via CO-RE feature check.
 * BPF_MAP_TYPE_RINGBUF was added in 5.8.
 * bpf_ringbuf_reserve was added at the same time.
 */
#if defined(__BPF_FEATURE_RINGBUF)
#define USES_RINGBUF 1
#elif defined(BPF_MAP_TYPE_RINGBUF)
#define USES_RINGBUF 1
#else
/* Fall back to compile-time detection via kernel version define.
 * Set KERNEL_VERSION in your CFLAGS if you know the target:
 *   -DKERNEL_VERSION=508 for 5.8
 */
#if defined(KERNEL_VERSION) && KERNEL_VERSION >= 508
#define USES_RINGBUF 1
#endif
#endif

#ifdef USES_RINGBUF

/*
 * Ring buffer variant (kernel 5.8+)
 */
#define DECLARE_OUTPUT_MAP(name, size_bytes)                    \
	struct {                                                \
		__uint(type, BPF_MAP_TYPE_RINGBUF);             \
		__uint(max_entries, (size_bytes));              \
	} name SEC(".maps")

/* Reserve + submit pattern for ring buffer.
 * Returns 0 on success, -1 if buffer full (event dropped).
 * Note: data is written directly into ring buffer — no copy.
 */
#define OUTPUT_RESERVE(map, type, varname)                              \
	type *varname = bpf_ringbuf_reserve(&(map), sizeof(type), 0);  \
	if (!(varname)) return 0

#define OUTPUT_SUBMIT(varname) bpf_ringbuf_submit(varname, 0)
#define OUTPUT_DISCARD(varname) bpf_ringbuf_discard(varname, 0)

/* One-shot output (copies data, less efficient than reserve+submit) */
static __always_inline int
__output_event_ringbuf(struct bpf_map *map, void *data, u64 size)
{
	return bpf_ringbuf_output(map, data, size, 0);
}
#define OUTPUT_EVENT(ctx, map, data, size) \
	__output_event_ringbuf(map, data, size)

#else /* !USES_RINGBUF — perf_event_array fallback */

/*
 * Perf event array variant (pre-5.8 compatibility)
 */
#define DECLARE_OUTPUT_MAP(name, size_bytes)                    \
	struct {                                                \
		__uint(type, BPF_MAP_TYPE_PERF_EVENT_ARRAY);    \
		__uint(key_size, sizeof(u32));                  \
		__uint(value_size, sizeof(u32));                \
	} name SEC(".maps")

/* No reserve pattern for perf_event_array — must use OUTPUT_EVENT */
#define OUTPUT_RESERVE(map, type, varname)  type varname##_buf = {}; type *varname = &varname##_buf
#define OUTPUT_SUBMIT(varname)  /* no-op: use OUTPUT_EVENT after filling */
#define OUTPUT_DISCARD(varname) /* no-op */

static __always_inline int
__output_event_perf(void *ctx, struct bpf_map *map, void *data, u64 size)
{
	return bpf_perf_event_output(ctx, map, BPF_F_CURRENT_CPU, data, size);
}
#define OUTPUT_EVENT(ctx, map, data, size) \
	__output_event_perf(ctx, map, data, size)

#endif /* USES_RINGBUF */

/*
 * Example usage pattern that works with both:
 *
 * DECLARE_OUTPUT_MAP(events, 256 * 1024);
 *
 * SEC("kprobe/vfs_read")
 * int BPF_KPROBE(trace_vfs_read) {
 *     struct my_event e = {};
 *     e.pid = bpf_get_current_pid_tgid() >> 32;
 *     e.ts  = bpf_ktime_get_ns();
 *     bpf_get_current_comm(e.comm, sizeof(e.comm));
 *
 * #ifdef USES_RINGBUF
 *     // Preferred: zero-copy reserve+submit
 *     OUTPUT_RESERVE(events, struct my_event, ep);
 *     *ep = e;
 *     OUTPUT_SUBMIT(ep);
 * #else
 *     // Fallback: copy via perf buffer
 *     OUTPUT_EVENT(ctx, &events, &e, sizeof(e));
 * #endif
 *     return 0;
 * }
 */

#endif /* __RINGBUF_COMPAT_BPF_H */
