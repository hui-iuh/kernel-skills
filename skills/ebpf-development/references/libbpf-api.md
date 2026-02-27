# libbpf API Reference

## Installation

```bash
# Ubuntu/Debian
sudo apt install libbpf-dev

# Fedora/RHEL
sudo dnf install libbpf-devel

# Build from source (for latest version)
git clone https://github.com/libbpf/libbpf
cd libbpf/src && make && sudo make install

# Check version
pkg-config --modversion libbpf
```

Minimum recommended: **libbpf 1.0** (stable API, 2022+).

---

## Skeleton-Based API (Recommended)

Skeletons are generated from compiled BPF objects and provide type-safe access.

### Generating a Skeleton

```makefile
%.skel.h: %.bpf.o
    bpftool gen skeleton $< name $(basename $(notdir $<)) > $@
```

The generated skeleton has:
- `struct <name>_bpf` — the skeleton struct
- `<name>_bpf__open()` — parse the BPF object
- `<name>_bpf__open_opts()` — parse with options
- `<name>_bpf__load(skel)` — load all programs and maps
- `<name>_bpf__attach(skel)` — attach all programs to their hooks
- `<name>_bpf__detach(skel)` — detach all programs
- `<name>_bpf__destroy(skel)` — cleanup and free all resources
- `skel->maps.<map_name>` — typed map handles
- `skel->progs.<prog_name>` — typed program handles
- `skel->links.<prog_name>` — attachment link handles
- `skel->rodata-><var>` — read-only data (set before load)
- `skel->bss-><var>` — zero-initialized data
- `skel->data-><var>` — mutable global data

### Full Lifecycle Example

```c
#include <stdio.h>
#include <signal.h>
#include <bpf/libbpf.h>
#include "my_prog.skel.h"

static volatile bool exiting = false;

static void sig_handler(int sig) { exiting = true; }

static int handle_event(void *ctx, void *data, size_t size) {
    struct event *e = data;
    printf("pid=%d comm=%s latency_us=%llu\n",
           e->pid, e->comm, e->latency_ns / 1000);
    return 0;
}

int main(void) {
    struct my_prog_bpf *skel;
    struct ring_buffer *rb = NULL;
    int err;

    // Set up libbpf error/debug output
    libbpf_set_print(libbpf_print_fn);

    signal(SIGINT, sig_handler);
    signal(SIGTERM, sig_handler);

    // Step 1: Open
    skel = my_prog_bpf__open();
    if (!skel) {
        fprintf(stderr, "Failed to open BPF skeleton\n");
        return 1;
    }

    // Step 2: Configure (before load)
    skel->rodata->target_pid = getpid();    // filter to current process
    bpf_map__set_max_entries(skel->maps.events, 1 << 20);  // resize map

    // Step 3: Load (verify + load into kernel)
    err = my_prog_bpf__load(skel);
    if (err) {
        fprintf(stderr, "Failed to load: %d\n", err);
        goto cleanup;
    }

    // Step 4: Attach (connect programs to hooks)
    err = my_prog_bpf__attach(skel);
    if (err) {
        fprintf(stderr, "Failed to attach: %d\n", err);
        goto cleanup;
    }

    // Step 5: Set up ring buffer consumer
    rb = ring_buffer__new(bpf_map__fd(skel->maps.events),
                          handle_event, NULL, NULL);
    if (!rb) {
        err = -errno;
        fprintf(stderr, "Failed to create ring buffer\n");
        goto cleanup;
    }

    // Step 6: Event loop
    printf("Tracing... Ctrl-C to stop.\n");
    while (!exiting) {
        err = ring_buffer__poll(rb, 100 /* timeout ms */);
        if (err == -EINTR) {
            err = 0;
            break;
        }
        if (err < 0) {
            fprintf(stderr, "ring_buffer__poll error: %d\n", err);
            break;
        }
    }

cleanup:
    ring_buffer__free(rb);
    my_prog_bpf__destroy(skel);
    return err < 0 ? 1 : 0;
}
```

---

## Error Handling

libbpf returns negative errno values on failure:

```c
// Modern approach: libbpf_strerror
char errmsg[256];
libbpf_strerror(err, errmsg, sizeof(errmsg));
fprintf(stderr, "Error: %s\n", errmsg);

// Or use strerror with errno:
if (err < 0) {
    fprintf(stderr, "Error: %s\n", strerror(-err));
}
```

### Setting up libbpf verbose output

```c
static int libbpf_print_fn(enum libbpf_print_level level,
                            const char *format, va_list args) {
    if (level == LIBBPF_DEBUG && !verbose)
        return 0;
    return vfprintf(stderr, format, args);
}

// Call before opening any BPF object
libbpf_set_print(libbpf_print_fn);
```

---

## Manual Program/Map Operations

When not using skeletons:

```c
// Open a BPF object file
struct bpf_object *obj = bpf_object__open("my_prog.bpf.o");

// Load all programs and maps
bpf_object__load(obj);

// Find a program by section name
struct bpf_program *prog = bpf_object__find_program_by_name(obj, "my_kprobe");

// Attach manually
struct bpf_link *link = bpf_program__attach(prog);  // uses SEC() info

// Or attach to specific hook
struct bpf_link *link = bpf_program__attach_kprobe(prog, false, "vfs_read");
struct bpf_link *link = bpf_program__attach_tracepoint(prog, "syscalls", "sys_enter_openat");
struct bpf_link *link = bpf_program__attach_xdp(prog, if_index);

// Find a map by name
struct bpf_map *map = bpf_object__find_map_by_name(obj, "my_hash");

// Get file descriptor
int map_fd = bpf_map__fd(map);

// Direct map operations (using fd)
bpf_map_update_elem(map_fd, &key, &value, BPF_ANY);
bpf_map_lookup_elem(map_fd, &key, &value);

// Cleanup
bpf_link__destroy(link);
bpf_object__close(obj);
```

---

## Ring Buffer API

```c
#include <bpf/libbpf.h>

// Callback type: return non-zero to stop consuming
typedef int (*ring_buffer_sample_fn)(void *ctx, void *data, size_t size);

// Create ring buffer consumer
struct ring_buffer *rb = ring_buffer__new(
    int map_fd,
    ring_buffer_sample_fn sample_cb,
    void *ctx,            // passed to callback
    const struct ring_buffer_opts *opts  // NULL for defaults
);

// Poll for events (returns number processed, or negative error)
int ring_buffer__poll(struct ring_buffer *rb, int timeout_ms);

// Consume all available without blocking
int ring_buffer__consume(struct ring_buffer *rb);

// Get epoll file descriptor (for integration with event loops)
int ring_buffer__epoll_fd(const struct ring_buffer *rb);

// Free resources
void ring_buffer__free(struct ring_buffer *rb);

// Multiple ring buffers in one consumer
struct ring_buffer *rb = ring_buffer__new(fd1, cb, ctx, NULL);
ring_buffer__add(rb, fd2, cb, ctx);  // add more maps
```

---

## Perf Buffer API

```c
typedef void (*perf_buffer_sample_fn)(void *ctx, int cpu, void *data, u32 size);
typedef void (*perf_buffer_lost_fn)(void *ctx, int cpu, u64 lost);

struct perf_buffer *pb = perf_buffer__new(
    int map_fd,
    size_t page_cnt,        // pages per CPU, must be power of 2
    perf_buffer_sample_fn sample_cb,
    perf_buffer_lost_fn lost_cb,
    void *ctx,
    const struct perf_buffer_opts *opts
);

int perf_buffer__poll(struct perf_buffer *pb, int timeout_ms);
int perf_buffer__consume(struct perf_buffer *pb);
void perf_buffer__free(struct perf_buffer *pb);
```

---

## Map Iteration (Userspace)

```c
// Iterate over all key-value pairs in a hash map
u32 key, next_key;
u64 value;
int fd = bpf_map__fd(map);

// Get first key (pass NULL as prev_key)
int err = bpf_map_get_next_key(fd, NULL, &key);
while (!err) {
    bpf_map_lookup_elem(fd, &key, &value);
    printf("key=%u val=%llu\n", key, value);
    err = bpf_map_get_next_key(fd, &key, &next_key);
    key = next_key;
}
// err == -ENOENT means we've exhausted all keys
```

---

## BPF Link API (Persistent Attachments)

BPF links persist until the file descriptor is closed or the link is explicitly destroyed.

```c
// Attach via link (more control than direct attach)
struct bpf_link *link = bpf_program__attach(prog);

// Save link to BPF filesystem (persists after process exits)
bpf_link__pin(link, "/sys/fs/bpf/my_link");

// Detach/destroy
bpf_link__destroy(link);

// Unpin from filesystem
unlink("/sys/fs/bpf/my_link");
```

---

## Compile and Link

Minimal Makefile:

```makefile
CLANG ?= clang
BPFTOOL ?= bpftool
ARCH := $(shell uname -m | sed 's/x86_64/x86/' | sed 's/aarch64/arm64/')
LIBBPF_INC := /usr/include

CFLAGS := -Wall -O2 -g
BPF_CFLAGS := -O2 -g -target bpf -D__TARGET_ARCH_$(ARCH) -I$(LIBBPF_INC)

.PHONY: all clean

all: my_prog

vmlinux.h:
    $(BPFTOOL) btf dump file /sys/kernel/btf/vmlinux format c > $@

%.bpf.o: %.bpf.c vmlinux.h
    $(CLANG) $(BPF_CFLAGS) -c $< -o $@

%.skel.h: %.bpf.o
    $(BPFTOOL) gen skeleton $< name $(basename $(notdir $<)) > $@

my_prog: my_prog.c my_prog.skel.h
    $(CC) $(CFLAGS) $< -o $@ -lbpf -lelf -lz

clean:
    rm -f *.o *.skel.h vmlinux.h my_prog
```
