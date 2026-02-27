# Dynamic Debug (dyndbg) Guide

## What Is Dynamic Debug

Dynamic debug is a kernel feature that allows you to enable or disable individual `pr_debug()` and `dev_dbg()` (and related family) print statements at runtime, without recompiling the kernel or any module. Each call site is individually controllable.

In a kernel built without `CONFIG_DYNAMIC_DEBUG`, `pr_debug()` calls compile to nothing (they are elided entirely by the preprocessor). With `CONFIG_DYNAMIC_DEBUG=y`, each call site is compiled in but disabled by default. When you enable a call site, the kernel patches in a jump to the print code; when disabled, it executes a single NOP. The overhead of a disabled dyndbg call site is therefore a single NOP instruction — effectively zero.

**Requires:** `CONFIG_DYNAMIC_DEBUG=y` in the kernel configuration. Verify:
```bash
grep CONFIG_DYNAMIC_DEBUG /boot/config-$(uname -r)
# or
zcat /proc/config.gz | grep DYNAMIC_DEBUG
```

**Note:** `CONFIG_DYNAMIC_DEBUG_CORE=y` is a lighter variant that provides the infrastructure but does not enable `pr_debug()` for all drivers. `CONFIG_DYNAMIC_DEBUG=y` implies CORE and additionally enables the dyndbg facilities for all call sites that use `pr_debug()`.

---

## The Control File

All dynamic debug configuration is performed through a single file:
```
/sys/kernel/debug/dynamic_debug/control
```

This file requires debugfs to be mounted:
```bash
mount | grep debugfs
# If not mounted:
mount -t debugfs none /sys/kernel/debug
```

**Reading the control file** shows all registered call sites and their current state:
```bash
cat /sys/kernel/debug/dynamic_debug/control
```

Output format (one line per call site):
```
drivers/usb/core/hub.c:1234 [usbcore]hub_port_connect =p "port %d, status %x\n"
# filename:line [module]function flags format
```

The `flags` column shows which output modifiers are active. An `=` means no flags are set (disabled); `=p` means the print flag is set (enabled).

---

## Query Syntax

You write queries to the control file in the format:
```
<match-spec> [<match-spec> ...] <flags>
```

Where `<match-spec>` is one of:

| Keyword | Example | Meaning |
|---|---|---|
| `func` | `func hub_port_connect` | Match exact function name |
| `file` | `file drivers/usb/core/hub.c` | Match by source file path (full or partial) |
| `module` | `module usbcore` | Match all call sites in a module |
| `line` | `line 1234` | Match exact line number |
| `line` | `line 1234-1300` | Match a range of line numbers |
| `format` | `format "port %d"` | Match call sites whose format string contains this substring |

Multiple match specs are ANDed together:
```bash
# Enable in a specific file, only in a line range
echo 'file net/ipv4/tcp.c line 1234-1300 +p' > /sys/kernel/debug/dynamic_debug/control
```

Omitting all match specs matches every call site (enables/disables everything):
```bash
echo '+p' > /sys/kernel/debug/dynamic_debug/control   # enable ALL pr_debug — very noisy
```

---

## Flags

Flags control what information is printed alongside the debug message. Write `+flag` to add a flag, `-flag` to remove it, `=flag` to set exactly (remove all others and set this one).

| Flag | Description |
|---|---|
| `p` | **Print** — enable the call site. This is the flag you use to turn on debug output. |
| `f` | Include the **function name** in the output. |
| `l` | Include the **line number** in the output. |
| `m` | Include the **module name** in the output. |
| `t` | Include the **thread ID** (task name and PID) in the output. |
| `_` | No flags (use `=_` to reset a call site to disabled with no decorations). |

**Most common flags:**
- `+p` — just enable the message, as-is
- `+ptfl` — enable with function name, thread ID, and line number (maximum context)

---

## Examples

**Enable all debug messages in a module:**
```bash
echo 'module usb +p' > /sys/kernel/debug/dynamic_debug/control
echo 'module usbcore +p' > /sys/kernel/debug/dynamic_debug/control
```

**Enable debug messages in a specific source file:**
```bash
echo 'file drivers/usb/core/hub.c +p' > /sys/kernel/debug/dynamic_debug/control
```

**Enable in a file with extra context (function name, line, module):**
```bash
echo 'file drivers/usb/core/hub.c +ptfl' > /sys/kernel/debug/dynamic_debug/control
```

**Enable only a specific function:**
```bash
echo 'func hub_port_connect +p' > /sys/kernel/debug/dynamic_debug/control
```

**Enable a line range in a file:**
```bash
echo 'file net/ipv4/tcp.c line 1234-1300 +p' > /sys/kernel/debug/dynamic_debug/control
```

**Enable call sites whose format string matches a pattern:**
```bash
echo 'format "tx timeout" +p' > /sys/kernel/debug/dynamic_debug/control
```

**Combine multiple criteria (AND):**
```bash
# Only enable in hub.c AND only in lines 500-700
echo 'file drivers/usb/core/hub.c line 500-700 +p' > /sys/kernel/debug/dynamic_debug/control
```

**Disable a module's debug output:**
```bash
echo 'module usbcore -p' > /sys/kernel/debug/dynamic_debug/control
```

**Disable all dynamic debug (reset everything):**
```bash
echo '=_' > /sys/kernel/debug/dynamic_debug/control
```

**View what is currently enabled:**
```bash
# Show only enabled call sites (those with the 'p' flag set)
grep '=p' /sys/kernel/debug/dynamic_debug/control

# Show all call sites for a module
grep '\[usbcore\]' /sys/kernel/debug/dynamic_debug/control
```

---

## Kernel Command Line (Boot-Time)

You can enable dynamic debug before the control file is available by passing `dyndbg` on the kernel command line. This is useful for debugging boot-time issues.

In your bootloader configuration (e.g., GRUB):
```
GRUB_CMDLINE_LINUX="... dyndbg=\"file usb.c +p; module usb +p\""
```

Or in `/etc/default/grub`:
```bash
GRUB_CMDLINE_LINUX='dyndbg="module usbcore +p; file drivers/net/ethernet/intel/e1000e/*.c +p"'
```

Multiple queries are separated by semicolons. After editing, run `update-grub` and reboot.

**Core kernel call sites** (those in code that runs before modules load) can be enabled with:
```
dyndbg="file init/main.c +p; module kernel +p"
```

---

## Module Load-Time (modprobe)

When loading a module, pass `dyndbg` as a module parameter to enable debug messages immediately on load:

```bash
# Enable all pr_debug in the module on load
modprobe my_module dyndbg=+p

# Enable with extra decorators
modprobe my_module dyndbg="+ptfl"

# Enable only in a specific function
modprobe usbcore dyndbg="func hub_port_connect +p"

# Enable and pass other module parameters at the same time
modprobe my_driver param1=value dyndbg=+p
```

This is equivalent to writing to the control file after the module loads, but happens atomically during module initialization — useful when the bug occurs in the module's `init` function.

---

## Viewing Output

Dynamic debug messages go to the kernel log ring buffer, the same place as `printk()` output. View them with:

```bash
# View current kernel log
dmesg

# Follow in real time
dmesg -w

# With timestamps
dmesg -Tw

# Filter by log level (debug messages are level 7)
dmesg -l debug
```

If you're not seeing output, check:
1. The kernel log level: `cat /proc/sys/kernel/printk` — the first number is the console log level. Debug messages (level 7) only appear if the console log level is 8.
   ```bash
   echo 8 > /proc/sys/kernel/printk   # allow debug messages to console
   ```
2. `dmesg` still captures all messages regardless of the console log level.
3. Rate limiting: if a message is printed very frequently, `printk_ratelimit()` may suppress repeats. The dyndbg infrastructure itself does not add rate limiting, but individual call sites might be inside rate-limited code paths.

---

## pr_debug Family

These macros are all controlled by dynamic debug when `CONFIG_DYNAMIC_DEBUG=y`:

| Macro | Usage |
|---|---|
| `pr_debug(fmt, ...)` | General-purpose debug print (uses `printk(KERN_DEBUG ...)`) |
| `dev_dbg(dev, fmt, ...)` | Device-aware debug print (prepends device name automatically) |
| `netdev_dbg(dev, fmt, ...)` | Network device debug print |
| `pr_devel(fmt, ...)` | Developer-level messages; only compiled in with `DEBUG` defined |

Note: `pr_debug()` is a no-op when `CONFIG_DYNAMIC_DEBUG` is not set AND the file does not define `DEBUG` before including headers. With `CONFIG_DYNAMIC_DEBUG=y`, it is always compiled in but controlled at runtime.

---

## Practical Tips

**Finding the right module name:**
```bash
lsmod | grep partial_name
# or
cat /sys/kernel/debug/dynamic_debug/control | grep "partial_path"
```

**Finding call sites for a subsystem:**
```bash
grep '\[e1000e\]' /sys/kernel/debug/dynamic_debug/control | wc -l   # count
grep '\[e1000e\]' /sys/kernel/debug/dynamic_debug/control | head -10  # preview
```

**Enabling debug for a driver you're developing:**
During development, in your `Makefile`:
```makefile
ccflags-y += -DDEBUG
```
This enables all `pr_debug()` and `dev_dbg()` at compile time, bypassing dyndbg entirely. This is simpler during active development; switch to dyndbg for production debugging.

**Scripting multiple enables:**
```bash
for mod in usb usbcore ehci_hcd xhci_hcd; do
    echo "module $mod +p" > /sys/kernel/debug/dynamic_debug/control
done
```
