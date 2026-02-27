# Kernel API Compatibility Table

This table documents API changes that commonly cause confusion. When writing code for a specific kernel version, check here first.

**Default assumption:** When no kernel version is specified, target **LTS kernels**: 5.15, 6.1, 6.6.

---

## task_struct Changes

| API | Changed in | Old form | New form | Notes |
|---|---|---|---|---|
| `task_struct->state` | **5.14** | `task->state` | `task->__state` | Field renamed to `__state` |
| `set_task_state()` | **5.14** | `set_task_state(t, s)` | `WRITE_ONCE(t->__state, s)` | Macro removed |
| `task_struct->pid` | stable | always `.pid` = TID | — | `.tgid` is the POSIX PID |
| `task_state_to_char()` | 5.14 | Updated to use `__state` | — | Internal function |
| `wake_up_process()` | stable | unchanged | — | Wakes sleeping task |
| `task_struct->comm` | stable | `TASK_COMM_LEN` = 16 | — | Null-terminated |
| `task_struct->mm` | stable | kernel threads have `mm = NULL` | — | Use `get_task_mm()` for safe access |
| `task_struct->files` | stable | `task->files->fdt` for FD table | — | Protected by `files->file_lock` |
| `task_struct->fs` | stable | `task->fs` = fs_struct | — | For cwd, root |
| `task_struct->signal` | stable | shared by all threads | — | POSIX signal state |
| `task_struct->sighand` | stable | signal handlers | — | Protected by `->siglock` |
| `task_struct->nsproxy` | stable | namespace proxy | — | PID, UTS, NET namespaces |

---

## Memory Management Changes

| API | Changed in | Old form | New form | Notes |
|---|---|---|---|---|
| `mmap_sem` | **5.8** | `down_read(&mm->mmap_sem)` | `mmap_read_lock(mm)` | Read lock on mmap |
| `mmap_sem` | **5.8** | `down_write(&mm->mmap_sem)` | `mmap_write_lock(mm)` | Write lock on mmap |
| `mmap_sem` | **5.8** | `up_read(&mm->mmap_sem)` | `mmap_read_unlock(mm)` | — |
| `get_user_pages` | **5.9** | `get_user_pages(tsk, mm, addr, ...)` 8 args | `get_user_pages(addr, ...)` 6 args | Removed `tsk` and `mm` (uses `current` and `current->mm`) |
| `get_user_pages_fast` | **5.8** | 4 args | 5 args added `locked` param | — |
| `page → folio` | **5.16+** | `struct page *` everywhere | `struct folio *` preferred in new code | Migration is ongoing; old APIs still work |
| `SetPageUptodate()` | stable | page flags | Folio equivalent: `folio_mark_uptodate()` | — |
| `find_get_page()` | 5.15 | `find_get_page(mapping, index)` | `filemap_get_folio()` preferred | Page cache lookup |
| `__free_pages()` | stable | unchanged | — | — |
| `alloc_page()` | stable | unchanged | — | — |
| `virt_to_page()` | stable | unchanged | — | — |
| `page_address()` | stable | unchanged | — | — |

---

## Block Layer Changes

| API | Changed in | Old form | New form | Notes |
|---|---|---|---|---|
| `blk_alloc_queue` | **5.7** | `blk_alloc_queue(GFP_KERNEL)` | `blk_alloc_queue(numa_node)` | GFP flag removed |
| `request_queue->make_request_fn` | **5.9** | set `q->make_request_fn` | Use `blk_mq_make_request` | — |
| `blk_mq_ops->queue_rq` | stable | unchanged | — | — |
| `bio_endio()` | stable | unchanged | — | — |
| `submit_bio()` | stable | unchanged | — | — |
| `generic_make_request()` | **5.9** | deprecated | `submit_bio()` | — |

---

## Timer API

| API | Changed in | Old form | New form | Notes |
|---|---|---|---|---|
| `init_timer()` | **4.15** | `init_timer(&t)` + set `.function`, `.data` | `timer_setup(&t, callback, flags)` | Removed .data member |
| Timer callback signature | **4.15** | `void cb(unsigned long data)` | `void cb(struct timer_list *t)` | Use `from_timer(priv, t, member)` in callback |
| `del_timer_sync()` | stable | unchanged | — | — |
| `mod_timer()` | stable | unchanged | — | — |
| High-res timers | stable | `hrtimer_init()`, `hrtimer_start()` | unchanged | Nanosecond precision |

---

## Time API

| API | Changed in | Old form | New form | Notes |
|---|---|---|---|---|
| `do_gettimeofday()` | **5.0** | deprecated | `ktime_get_real_ts64()` | Wall clock time |
| `getnstimeofday()` | **5.0** | deprecated | `ktime_get_real_ts64()` | Wall clock time |
| `get_seconds()` | **4.20** | deprecated | `ktime_get_real_seconds()` | — |
| `current_kernel_time()` | **5.0** | deprecated | `ktime_get_coarse_real_ts64()` | — |
| `ktime_get()` | stable | unchanged | — | Monotonic time |
| `ktime_get_ns()` | stable | unchanged | — | Monotonic nanoseconds |
| `ktime_get_boot_ns()` | stable | unchanged | — | Includes suspend |
| `ktime_get_real_ts64()` | 3.17 | — | current | Wall clock, struct timespec64 |

---

## Scheduler / Wait Queue

| API | Changed in | Old form | New form | Notes |
|---|---|---|---|---|
| `DECLARE_WAITQUEUE` | stable | unchanged | — | — |
| `add_wait_queue()` | stable | unchanged | — | — |
| `wait_event_interruptible()` | stable | unchanged | — | — |
| `wake_up()` | stable | unchanged | — | — |
| `schedule_timeout()` | stable | unchanged | — | — |
| `set_current_state()` | stable | unchanged | — | Sets task state |
| `task->state` → `task->__state` | **5.14** | See above | — | Don't access directly |

---

## Networking

| API | Changed in | Old form | New form | Notes |
|---|---|---|---|---|
| `sk_buff->data` | stable | unchanged | — | Packet data pointer |
| `skb_put()` | stable | unchanged | — | Extend tail |
| `skb_push()` | stable | unchanged | — | Extend head |
| `skb_pull()` | stable | unchanged | — | Trim head |
| `sk_filter` → BPF socket filter | stable | `sk_filter_trim_cap` | unchanged | — |
| `net_device->netdev_ops` | stable | unchanged | — | — |
| `register_netdev()` | stable | unchanged | — | — |
| `alloc_etherdev()` | stable | unchanged | — | — |

---

## Filesystem / VFS

| API | Changed in | Old form | New form | Notes |
|---|---|---|---|---|
| `register_filesystem()` | stable | unchanged | — | — |
| `inode->i_mapping->a_ops` | stable | unchanged | — | Address space ops |
| `generic_file_read_iter()` | stable | unchanged | — | — |
| `vfs_read()` / `vfs_write()` | stable | unchanged | — | — |
| `d_alloc_name()` | stable | unchanged | — | — |
| `iget_locked()` | stable | unchanged | — | — |
| `mark_inode_dirty()` | stable | unchanged | — | — |

---

## Module API

| API | Changed in | Old form | New form | Notes |
|---|---|---|---|---|
| `module_init()` / `module_exit()` | stable | unchanged | — | — |
| `MODULE_LICENSE()` | stable | `"GPL"`, `"GPL v2"`, `"Dual BSD/GPL"` | — | Affects helper availability |
| `request_module()` | stable | unchanged | — | Load a module |
| `try_module_get()` | stable | unchanged | — | Prevent unload |
| `module_put()` | stable | unchanged | — | Allow unload |
| `EXPORT_SYMBOL()` | stable | unchanged | — | — |
| `EXPORT_SYMBOL_GPL()` | stable | unchanged | — | GPL-only export |

---

## Miscellaneous

| API | Changed in | Old form | New form | Notes |
|---|---|---|---|---|
| `printk` log levels | **3.7** | `KERN_ERR "message"` | `pr_err("message")` | Preferred wrapper macros |
| `pr_err()`, `pr_info()`, etc. | **3.7** | — | current | Include `<linux/printk.h>` |
| `WARN_ON_ONCE()` | stable | unchanged | — | Rate-limited warning |
| `dump_stack()` | stable | unchanged | — | Print stack trace to dmesg |
| `panic()` | stable | unchanged | — | Kernel panic (non-recoverable) |
| `BUG_ON()` | stable | — | prefer `WARN_ON` | Hard crash; use sparingly |
| `kref` | stable | `kref_init`, `kref_get`, `kref_put` | unchanged | Reference counting |

---

## How to Check API at Runtime

```bash
# Check if a symbol exists in the running kernel
grep -r "task_struct" /proc/kallsyms | head -5

# Check kernel version
uname -r

# Check kernel config
cat /boot/config-$(uname -r) | grep CONFIG_FEATURE

# Find where an API changed (in kernel source)
git log --oneline --follow -p -- include/linux/sched.h | grep -A5 "__state"
```
