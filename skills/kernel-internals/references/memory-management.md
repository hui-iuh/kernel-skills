# Linux Kernel Memory Management

## Physical Memory Organization

```
Physical memory → pages (4KB default, also 2MB/1GB huge pages)
Pages → zones (DMA, Normal, HighMem on 32-bit)
Zones → per-CPU page allocator lists (free lists by order)
```

```c
// Page order: 2^order contiguous pages
alloc_pages(GFP_KERNEL, 0);   // order 0: 1 page (4KB)
alloc_pages(GFP_KERNEL, 1);   // order 1: 2 pages (8KB)
alloc_pages(GFP_KERNEL, 2);   // order 2: 4 pages (16KB)
// MAX_ORDER is typically 10 (4MB allocation)

// Get kernel virtual address from struct page
void *addr = page_address(page);

// Get struct page from virtual address
struct page *page = virt_to_page(addr);

// Get physical address
phys_addr_t pa = __pa(virt_addr);  // virtual → physical
void *va = __va(phys_addr);        // physical → virtual
```

## Allocator Hierarchy

```
High-level allocators (kmalloc, vmalloc)
          ↓
Slab allocator (SLUB, default; SLAB/SLOB alternatives)
          ↓
Page allocator (buddy system)
          ↓
Physical memory
```

## kmalloc — Small Kernel Allocations

```c
#include <linux/slab.h>

// Allocate size bytes, return kernel virtual address
// Returns NULL on failure — always check!
void *ptr = kmalloc(size, GFP_KERNEL);
if (!ptr) return -ENOMEM;

// Zero-initialized (equivalent to kmalloc + memset)
void *ptr = kzalloc(size, GFP_KERNEL);

// Reallocate (like realloc)
ptr = krealloc(ptr, new_size, GFP_KERNEL);

// Free
kfree(ptr);  // safe to call with NULL

// Array allocation (n * size, checks for overflow)
void *ptr = kmalloc_array(n, sizeof(struct foo), GFP_KERNEL);

// Zero-initialized array
void *ptr = kcalloc(n, sizeof(struct foo), GFP_KERNEL);
```

**Size limits:** kmalloc has size limits based on slab cache sizes. Practical maximum is typically 4MB (`KMALLOC_MAX_SIZE`), but avoid allocations > 32KB as they require high-order page allocations that may fail.

**Internally:** kmalloc maps to slab caches of fixed sizes (8, 16, 32, 64, 96, 128, 192, 256, ... bytes).

## vmalloc — Large Non-Contiguous Allocations

```c
#include <linux/vmalloc.h>

// Allocate virtually contiguous (not physically contiguous) memory
void *ptr = vmalloc(size);   // may sleep, maps individual pages
void *ptr = vzalloc(size);   // zero-initialized

// Free
vfree(ptr);
```

**When to use vmalloc:**
- Size > 4MB
- Physical contiguity not needed (can't use for DMA)
- Can sleep (vmalloc uses `GFP_KERNEL`)
- Use cases: module loading, BPF programs, large firmware buffers

**Overhead:** vmalloc needs to set up page table entries for each page, which is slower than kmalloc and requires TLB maintenance.

## Slab Caches — Efficient Object Allocation

```c
#include <linux/slab.h>

// Create a slab cache at module init
static struct kmem_cache *my_cache;

my_cache = kmem_cache_create(
    "my_object",             // name (appears in /proc/slabinfo)
    sizeof(struct my_obj),   // object size
    0,                       // alignment (0 = default)
    SLAB_HWCACHE_ALIGN |     // align to hardware cache line
    SLAB_RECLAIM_ACCOUNT |   // account for memory reclaim
    SLAB_MEM_SPREAD,         // spread allocations across nodes
    NULL                     // optional constructor
);

// Allocate one object
struct my_obj *obj = kmem_cache_alloc(my_cache, GFP_KERNEL);
if (!obj) return -ENOMEM;

// Return to cache (faster than kfree)
kmem_cache_free(my_cache, obj);

// Destroy cache at module exit
kmem_cache_destroy(my_cache);
```

**Why slab caches?**
- No fragmentation for fixed-size objects
- Constructor can pre-initialize objects
- Efficient: no size header overhead, no splitting/merging
- Used for dentries, inodes, sock, etc.

## Memory Zones

| Zone | Addresses | Purpose |
|---|---|---|
| `ZONE_DMA` | 0-16MB | Old ISA DMA devices |
| `ZONE_DMA32` | 0-4GB | 32-bit DMA devices |
| `ZONE_NORMAL` | 16MB+ (or 4GB+) | Normal kernel memory |
| `ZONE_HIGHMEM` | >896MB (32-bit only) | Not permanently mapped |

On 64-bit systems, `ZONE_HIGHMEM` doesn't exist — all physical memory is permanently mapped.

## GFP Flags Deep Dive

```c
// Zone modifiers
GFP_DMA        = __GFP_DMA          // allocate from ZONE_DMA
GFP_DMA32      = __GFP_DMA32        // allocate from ZONE_DMA32
GFP_HIGHUSER   = __GFP_HIGHMEM | __GFP_MOVABLE  // userspace high mem

// Compound flags (most commonly used)
GFP_KERNEL     = __GFP_RECLAIM | __GFP_IO | __GFP_FS  // normal kernel alloc
GFP_NOWAIT     = __GFP_KSWAPD_RECLAIM  // trigger kswapd but don't wait
GFP_ATOMIC     = __GFP_HIGH | __GFP_KSWAPD_RECLAIM  // no sleep, emergency reserve
GFP_NOFS       = __GFP_RECLAIM | __GFP_IO  // no filesystem reclaim
GFP_NOIO       = __GFP_RECLAIM  // no I/O reclaim at all
GFP_USER       = __GFP_RECLAIM | __GFP_IO | __GFP_FS | __GFP_HARDWALL  // userspace alloc

// Modifiers
__GFP_ZERO     // zero-initialize the allocated memory
__GFP_NOWARN   // suppress allocation failure warnings
__GFP_RETRY_MAYFAIL  // retry harder, but may still fail
__GFP_NOFAIL   // MUST succeed (OOM killer will be invoked) — avoid
__GFP_NORETRY  // fail fast, don't retry
__GFP_COMP     // allocate compound pages
__GFP_MOVABLE  // page can be migrated
```

## Memory Reclaim

When the system is under memory pressure, the kernel reclaims memory:

1. **kswapd**: Kernel swap daemon, wakes up when low on memory, writes dirty pages to swap
2. **Direct reclaim**: Allocating task itself runs reclaim before its `GFP_KERNEL` allocation
3. **OOM killer**: Last resort — kills a process to free memory

```c
// Shrinker: register callback for memory pressure notification
static struct shrinker my_shrinker = {
    .count_objects = my_count_fn,
    .scan_objects = my_scan_fn,
    .seeks = DEFAULT_SEEKS,
};
register_shrinker(&my_shrinker);
```

## Huge Pages

```c
#include <linux/huge_mm.h>

// Allocate 2MB huge page
struct page *hpage = alloc_pages(GFP_TRANSHUGE, HPAGE_PMD_ORDER);

// Check if a page is part of a transparent huge page
if (PageTransHuge(page)) { ... }
```

Transparent Huge Pages (THP) automatically use 2MB pages when possible; controlled by `/sys/kernel/mm/transparent_hugepage/enabled`.

## Memory Statistics

```bash
# Free/used memory overview
cat /proc/meminfo

# Per-process memory
cat /proc/<pid>/status | grep -i vm
cat /proc/<pid>/smaps  # detailed memory map

# Slab allocator stats
cat /proc/slabinfo

# Memory zones
cat /proc/zoneinfo

# Virtual memory statistics
cat /proc/vmstat
```
