# Out-of-Tree Kernel Module Development

## Module Structure

Every loadable kernel module must define at minimum:

- An **init function** marked `__init` — called when the module is loaded with `insmod` or `modprobe`
- An **exit function** marked `__exit` — called when the module is unloaded with `rmmod`
- `MODULE_LICENSE` — required; determines which kernel symbols are accessible (GPL-only exports are only visible to GPL-licensed modules)
- Registration macros: `module_init()` and `module_exit()` tell the kernel which functions to call

The `__init` annotation places the function in a section that is freed after the module finishes loading. The `__exit` annotation is optimized away if the kernel is built without module unloading support (`CONFIG_MODULE_UNLOAD` not set).

---

## Minimal Module Template

```c
#include <linux/module.h>
#include <linux/kernel.h>
#include <linux/init.h>

MODULE_LICENSE("GPL");
MODULE_AUTHOR("Your Name");
MODULE_DESCRIPTION("Minimal module — does nothing useful");
MODULE_VERSION("0.1");

static int __init my_module_init(void)
{
    pr_info("my_module: loaded\n");
    return 0;    /* non-zero return aborts loading */
}

static void __exit my_module_exit(void)
{
    pr_info("my_module: unloaded\n");
}

module_init(my_module_init);
module_exit(my_module_exit);
```

The `pr_info()` macro is the preferred way to write to the kernel log. It prepends the log level (`KERN_INFO`) and the module name automatically when `pr_fmt` is defined. For errors use `pr_err()`, for debug messages use `pr_debug()` (compiled out unless `DEBUG` is defined or `CONFIG_DYNAMIC_DEBUG` is enabled).

---

## Out-of-Tree Makefile

```makefile
# Object files to build. The name before .o must match the .c source file.
obj-m += my_module.o

# For a module built from multiple source files:
# my_module-objs := file1.o file2.o utils.o
# obj-m += my_module.o

# KDIR: path to the kernel build tree.
# Default: headers for the currently running kernel.
# Override: make KDIR=/path/to/custom/kernel/source
KDIR ?= /lib/modules/$(shell uname -r)/build

# PWD is automatically set by make; M=$(PWD) tells the kernel Makefile
# where the out-of-tree source lives.
all:
	make -C $(KDIR) M=$(PWD) modules

clean:
	make -C $(KDIR) M=$(PWD) clean

# Optional: install the module to the running kernel's module directory
install:
	make -C $(KDIR) M=$(PWD) modules_install
	depmod -a
```

**Note:** The indentation in Makefiles must be a real tab character, not spaces.

---

## Building

```bash
# Build against the currently running kernel
make

# Build against a custom kernel source tree
make KDIR=/home/user/linux-6.8

# Build for a different architecture (cross-compile)
make ARCH=x86_64 CROSS_COMPILE=x86_64-linux-gnu- KDIR=/path/to/kernel

# Parallel build (useful for multi-file modules)
make -j$(nproc)
```

A successful build produces `my_module.ko` in the current directory. Other generated files (`my_module.o`, `my_module.mod.c`, `modules.order`, `Module.symvers`) are build artifacts.

`Module.symvers` is important if your module exports symbols that another module depends on. Keep it alongside `my_module.ko` or place it where the dependent module's build can find it via `KBUILD_EXTRA_SYMBOLS`.

---

## Loading and Unloading

```bash
# Load the module (requires root or CAP_SYS_MODULE)
sudo insmod my_module.ko

# Load with parameters
sudo insmod my_module.ko my_param=42 debug=1

# Load via modprobe (searches /lib/modules/$(uname -r)/; requires install step)
sudo modprobe my_module

# Check if loaded
lsmod | grep my_module

# Show module info and parameters
modinfo my_module.ko

# Unload the module
sudo rmmod my_module

# Force unload even if the module says it's in use (DANGEROUS — can crash)
sudo rmmod -f my_module

# Check reference count before unloading
cat /sys/module/my_module/refcnt
```

---

## Viewing Module Output

```bash
# Show the last 20 kernel log messages
dmesg | tail -20

# Watch kernel log in real time (Ctrl-C to stop)
dmesg -w

# Show messages with timestamps since last boot
dmesg -T

# Filter to just your module's messages
dmesg | grep my_module

# Alternatively, read the kernel log buffer directly (raw, no formatting)
cat /proc/kmsg          # blocks waiting for new messages
```

`pr_debug()` messages are suppressed by default. To enable them at runtime with `CONFIG_DYNAMIC_DEBUG=y`:

```bash
# Enable debug messages from a specific file
echo 'file my_module.c +p' > /sys/kernel/debug/dynamic_debug/control

# Enable all debug messages from the module
echo 'module my_module +p' > /sys/kernel/debug/dynamic_debug/control

# Disable them
echo 'module my_module -p' > /sys/kernel/debug/dynamic_debug/control
```

---

## Module Parameters

Module parameters let you configure the module at load time without recompiling:

```c
#include <linux/moduleparam.h>

static int my_value = 10;           /* default value */
static bool verbose = false;
static char *name = "default";

module_param(my_value, int, 0644);
MODULE_PARM_DESC(my_value, "An integer parameter (default: 10)");

module_param(verbose, bool, 0444);  /* 0444: world-readable, not writable */
MODULE_PARM_DESC(verbose, "Enable verbose output (default: false)");

module_param(name, charp, 0444);    /* charp: char pointer (string) */
MODULE_PARM_DESC(name, "A string parameter (default: 'default')");
```

The third argument to `module_param` is the `sysfs` permission bits:
- `0` — parameter not visible in sysfs
- `0444` — readable but not writable after load
- `0644` — readable and writable after load (via `/sys/module/my_module/parameters/my_value`)

```bash
# Set at load time
sudo insmod my_module.ko my_value=99 verbose=1 name=test

# Read/write after loading (if sysfs permission allows)
cat /sys/module/my_module/parameters/my_value
echo 200 > /sys/module/my_module/parameters/my_value
```

For arrays: `module_param_array(arr, type, &nelem, perm)` where `nelem` is updated with the actual count of elements passed.

---

## Exporting Symbols

To make functions or variables available to other modules:

```c
/* Exported to any module (GPL and non-GPL) */
EXPORT_SYMBOL(my_function);

/* Exported only to GPL-licensed modules */
EXPORT_SYMBOL_GPL(my_function);

/* Exported only to GPL-licensed modules, but may be removed in the future */
EXPORT_SYMBOL_GPL_FUTURE(my_function);
```

`EXPORT_SYMBOL_GPL` is the norm for new kernel code. Most modern kernel APIs use it. If you use a GPL-only export in a non-GPL module, the module will fail to load with "Unknown symbol" (the symbol is in `Module.symvers` but gated by license).

When a module `B` depends on symbols exported by module `A`:
1. Build `A` first — this generates `A`'s `Module.symvers`
2. Place `A`'s `Module.symvers` in `B`'s source directory, or set `KBUILD_EXTRA_SYMBOLS=/path/to/A/Module.symvers`
3. Load `A` before `B`: `sudo insmod A.ko && sudo insmod B.ko`
4. Unload in reverse order: `sudo rmmod B && sudo rmmod A`

---

## Cross-Compilation for QEMU Testing

When building on an x86_64 host for an x86_64 QEMU guest (most common case), no cross-compilation is needed — just point `KDIR` at the kernel source you configured for QEMU.

For cross-compiling (e.g., building on x86 for ARM64):

```bash
# Install the cross-compiler
apt install gcc-aarch64-linux-gnu

# Build the module
make ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- KDIR=/path/to/arm64-kernel
```

For building inside the QEMU guest itself: use a 9P virtfs share (see `qemu-setup.md`) to expose the kernel source tree and module source to the guest, then build natively inside the VM where `uname -r` returns the correct version.

---

## Common Errors and Fixes

### "version magic mismatch"

```
insmod: ERROR: could not insert module my_module.ko: Invalid module format
dmesg: my_module: version magic '6.8.0-custom SMP preempt mod_unload' should be '6.8.1-generic SMP preempt mod_unload'
```

**Cause:** The module was built against a different kernel version than the one currently running.

**Fix:** Rebuild against the correct kernel headers:
```bash
make KDIR=/lib/modules/$(uname -r)/build
```

If building for QEMU: build the module against the same kernel source tree you used to build `bzImage`. If the kernel was compiled with `CONFIG_LOCALVERSION`, that string must also match.

### "Unknown symbol in module"

```
insmod: ERROR: could not insert module my_module.ko: Unknown symbol in module
dmesg: my_module: Unknown symbol my_exported_func (err -2)
```

**Cause:** Either the symbol does not exist in the running kernel, or it is a GPL-only export and your module lacks `MODULE_LICENSE("GPL")`, or a dependency module is not loaded.

**Fix options:**
1. Check if the symbol exists: `grep my_exported_func /proc/kallsyms`
2. Check the license: add `MODULE_LICENSE("GPL")` to your module
3. Load the dependency module first: `sudo modprobe dependency_module`
4. Check if the kernel was compiled with the needed subsystem enabled

### "Operation not permitted" on insmod

```
insmod: ERROR: could not insert module my_module.ko: Operation not permitted
```

**Possible causes:**
- Secure Boot is enabled and the module is not signed — disable Secure Boot in UEFI firmware, or sign the module:
  ```bash
  /usr/src/linux-headers-$(uname -r)/scripts/sign-file sha256 \
      /path/to/signing_key.pem /path/to/signing_cert.pem my_module.ko
  ```
- `CONFIG_MODULE_UNLOAD` is not set and you are trying to load a module that cannot be unloaded (unusual)
- Lockdown mode is active (`/sys/kernel/security/lockdown`): certain kernels restrict module loading when lockdown is enforced

### Module stuck in use / cannot unload

```
rmmod: ERROR: Module my_module is in use
```

**Diagnosis:**
```bash
lsmod | grep my_module          # shows use count and dependents
cat /sys/module/my_module/refcnt
```

**Cause:** Something holds a reference to the module. This can be:
- Another module that depends on it
- An open file descriptor to a device the module registered
- A lingering kthread or timer inside the module

**Fix:** Ensure the exit function cancels all timers, flushes all workqueues, and removes all device registrations before returning. Reference counting must reach zero for `rmmod` to succeed.

### Kernel oops on load

If the kernel oopses when loading the module, decode the stack trace:

```bash
# On the host, use the module's debug info:
addr2line -e my_module.ko 0xdeadbeef

# Or use the full kernel vmlinux:
scripts/decode_stacktrace.sh vmlinux < /proc/last_kmsg
```

Set `CONFIG_DEBUG_INFO=y` and `CONFIG_FRAME_POINTER=y` in the kernel config so that stack traces are accurate and decodable.

---

## Useful Kernel APIs for Module Writers

### Memory allocation

```c
#include <linux/slab.h>

void *ptr = kmalloc(size, GFP_KERNEL);    /* sleepable context */
void *ptr = kmalloc(size, GFP_ATOMIC);    /* interrupt context, no sleep */
kfree(ptr);

/* Zero-initialized */
void *ptr = kzalloc(size, GFP_KERNEL);

/* Array allocation: nmemb * size, overflow-safe */
void *ptr = kmalloc_array(nmemb, size, GFP_KERNEL);
```

### Synchronization

```c
#include <linux/mutex.h>
#include <linux/spinlock.h>

/* Mutex (sleepable, process context only) */
static DEFINE_MUTEX(my_mutex);
mutex_lock(&my_mutex);
/* ... critical section ... */
mutex_unlock(&my_mutex);

/* Spinlock (non-sleepable, safe in interrupt context) */
static DEFINE_SPINLOCK(my_lock);
unsigned long flags;
spin_lock_irqsave(&my_lock, flags);
/* ... critical section ... */
spin_unlock_irqrestore(&my_lock, flags);
```

### Timers and deferred work

```c
#include <linux/timer.h>
#include <linux/workqueue.h>

/* Timer (runs in softirq context — no sleeping) */
static struct timer_list my_timer;
timer_setup(&my_timer, my_timer_callback, 0);
mod_timer(&my_timer, jiffies + msecs_to_jiffies(1000));  /* 1s from now */
del_timer_sync(&my_timer);   /* cancel and wait; call in exit function */

/* Work queue (runs in process context — sleeping allowed) */
static struct work_struct my_work;
INIT_WORK(&my_work, my_work_function);
schedule_work(&my_work);
cancel_work_sync(&my_work);  /* cancel and wait; call in exit function */
```

Always call the `_sync` variants of cancellation functions in your exit function. Failing to do so risks a use-after-free if the callback fires after the module is unloaded.
