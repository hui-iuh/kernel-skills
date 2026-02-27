# QEMU Kernel Testing Setup

## Why QEMU

Running kernel experiments directly on your development machine is dangerous:
- A bug in your code can freeze or corrupt the host system
- You cannot easily test a kernel version different from the one running
- Recovering from a kernel panic requires a physical reboot

QEMU provides a completely isolated sandbox:
- Crashes in the guest do not affect the host
- You can boot any kernel binary, including one you built 30 seconds ago
- Guest state can be saved as a snapshot and restored instantly
- Multiple VMs can run in parallel for comparison testing
- KVM acceleration makes the VM fast enough for realistic workloads

---

## Prerequisites

You need three things:

1. **`qemu-system-x86_64`** — the QEMU emulator binary

   ```bash
   # Debian/Ubuntu
   apt install qemu-system-x86 qemu-kvm

   # Fedora/RHEL
   dnf install qemu-system-x86 qemu-kvm

   # macOS (note: no KVM on macOS; use -machine accel=hvf for Apple HVF)
   brew install qemu
   ```

   Verify KVM is usable: `ls -la /dev/kvm` — your user needs read/write access. On most distros, add yourself to the `kvm` group: `sudo usermod -aG kvm $USER`.

2. **A kernel image (`bzImage`)** — build one or use the distro's:

   ```bash
   # Build from source (in the kernel tree)
   make defconfig        # minimal working config
   make bzImage -j$(nproc)
   # Result: arch/x86/boot/bzImage

   # Or copy the running kernel's image
   cp /boot/vmlinuz-$(uname -r) ./bzImage
   ```

3. **A root filesystem (`rootfs.img`)** — a disk image with enough userland to be useful. Options range from a 5MB BusyBox image to a full Debian install.

---

## Minimal Kernel Config for Testing

When building a kernel specifically for QEMU testing, these config options are essential. Add them to your `.config` (or enable via `make menuconfig`):

```
# Basic virtio for disk and console
CONFIG_VIRTIO=y
CONFIG_VIRTIO_PCI=y
CONFIG_VIRTIO_BLK=y                  # virtio block device (for rootfs)
CONFIG_VIRTIO_CONSOLE=y              # virtio console (alternative to serial)

# Serial console (simpler, always works)
CONFIG_SERIAL_8250=y
CONFIG_SERIAL_8250_CONSOLE=y

# 9P for host file sharing
CONFIG_NET_9P=y
CONFIG_NET_9P_VIRTIO=y
CONFIG_9P_FS=y
CONFIG_9P_FS_POSIX_ACL=y

# BPF support (for BPF experiments)
CONFIG_BPF=y
CONFIG_BPF_SYSCALL=y
CONFIG_BPF_JIT=y
CONFIG_DEBUG_INFO_BTF=y              # required for CO-RE and bpftool btf
CONFIG_DEBUG_INFO_DWARF_TOOLCHAIN_DEFAULT=y

# Debugging aids
CONFIG_KALLSYMS=y
CONFIG_KALLSYMS_ALL=y
CONFIG_KGDB=y                        # kernel GDB stub (optional)
CONFIG_DEBUG_INFO=y
CONFIG_FRAME_POINTER=y               # proper stack traces
CONFIG_STACKTRACE=y
```

A fast way to start: `make kvm_guest.config` sets a minimal KVM-optimized config that boots in QEMU out of the box, then layer your additions on top.

---

## Building a Minimal Rootfs with BusyBox

BusyBox compiles a full UNIX userland into a single binary, making it ideal for a minimal test rootfs.

### Step 1: Build BusyBox statically

```bash
wget https://busybox.net/downloads/busybox-1.36.1.tar.bz2
tar xf busybox-1.36.1.tar.bz2
cd busybox-1.36.1
make defconfig
# Enable static linking: CONFIG_STATIC=y
sed -i 's/# CONFIG_STATIC is not set/CONFIG_STATIC=y/' .config
make -j$(nproc)
make install    # installs to _install/
```

### Step 2: Create the rootfs directory tree

```bash
mkdir -p rootfs/{bin,sbin,etc,proc,sys,dev,tmp,lib,lib64,usr/bin,usr/sbin}
cp -a busybox-1.36.1/_install/* rootfs/

# Minimal init script
cat > rootfs/init << 'EOF'
#!/bin/sh
mount -t proc none /proc
mount -t sysfs none /sys
mount -t devtmpfs none /dev 2>/dev/null || mdev -s

# Mount debugfs for ftrace
mount -t debugfs none /sys/kernel/debug 2>/dev/null

echo "Boot complete. Type 'poweroff' to exit."
exec /bin/sh
EOF
chmod +x rootfs/init
```

### Step 3: Pack into a disk image

```bash
# Create a 512MB ext4 image
dd if=/dev/zero of=rootfs.img bs=1M count=512
mkfs.ext4 rootfs.img

# Mount and populate (requires root or user namespaces)
sudo mkdir -p /mnt/rootfs
sudo mount -o loop rootfs.img /mnt/rootfs
sudo cp -a rootfs/* /mnt/rootfs/
sudo umount /mnt/rootfs
```

Alternatively, for an initramfs (loaded entirely into RAM, no disk image needed):

```bash
cd rootfs
find . | cpio -H newc -o | gzip > ../initramfs.cpio.gz
# Then use: -initrd initramfs.cpio.gz -append "... root=/dev/ram0"
```

---

## The Boot Command

```bash
qemu-system-x86_64 \
    -kernel bzImage \
    -append "console=ttyS0 root=/dev/sda rw nokaslr" \
    -drive file=rootfs.img,format=raw \
    -serial stdio \
    -nographic \
    -m 512M \
    -cpu host -enable-kvm \
    -smp 2
```

### Flag-by-flag explanation

| Flag | Meaning |
|---|---|
| `-kernel bzImage` | Boot this kernel image directly, no bootloader needed |
| `-append "..."` | Kernel command line arguments |
| `console=ttyS0` | Send kernel console output to the first serial port |
| `root=/dev/sda` | The root filesystem device (the `-drive` below) |
| `rw` | Mount root read-write |
| `nokaslr` | Disable KASLR; addresses in `/proc/kallsyms` match DWARF symbols |
| `-drive file=rootfs.img,format=raw` | Attach rootfs as a virtual disk (`/dev/sda` inside guest) |
| `-serial stdio` | Connect the guest's serial port to the host terminal |
| `-nographic` | No graphical window; use serial for all I/O |
| `-m 512M` | 512MB of guest RAM (increase to 1G+ for heavier workloads) |
| `-cpu host` | Expose the host CPU's features to the guest |
| `-enable-kvm` | Use Linux KVM acceleration (~native speed) |
| `-smp 2` | Give the guest 2 virtual CPUs |

To exit the VM: type `poweroff` inside the guest, or press `Ctrl-A X` to kill QEMU directly.

---

## Sharing Files Between Host and Guest via 9P virtfs

9P virtfs lets the guest mount a host directory directly. This is the most efficient way to transfer files (kernel modules, BPF objects, test scripts) into the VM without rebuilding the disk image.

### Host side: add to the QEMU command

```bash
qemu-system-x86_64 \
    ... \
    -virtfs local,path=/home/user/share,mount_tag=hostshare,security_model=none,id=hostshare
```

- `path=` — the host directory to expose (use an absolute path)
- `mount_tag=` — the name used to mount it inside the guest
- `security_model=none` — files appear with the guest process's UID/GID; simplest option

### Guest side: mount the shared directory

```bash
# Inside the VM:
mkdir -p /mnt/host
mount -t 9p hostshare /mnt/host -o trans=virtio,version=9p2000.L
```

Add to `/etc/fstab` in the guest for automatic mounting:

```
hostshare  /mnt/host  9p  trans=virtio,version=9p2000.L,rw  0  0
```

**Typical workflow:** build your module or BPF program on the host, drop it in the shared directory, then load it from `/mnt/host/` inside the VM. No reboot required.

---

## Alternative: virtio-net + SSH

For a more conventional setup with full network access:

```bash
qemu-system-x86_64 \
    ... \
    -netdev user,id=net0,hostfwd=tcp::2222-:22 \
    -device virtio-net-pci,netdev=net0
```

This creates a NAT network and forwards host port 2222 to guest port 22. Inside the guest, install and start sshd. Then from the host:

```bash
ssh -p 2222 root@localhost
scp -P 2222 my_module.ko root@localhost:/root/
```

---

## Using syzkaller's create-image.sh for a Debian Rootfs

syzkaller ships a script that creates a full Debian rootfs suitable for kernel testing. This gives you `apt`, Python, and most development tools inside the VM.

```bash
git clone https://github.com/google/syzkaller
cd syzkaller/tools
./create-image.sh -d bullseye -s 4096  # 4GB Debian Bullseye image
# Produces: bullseye.img  bullseye.id_rsa  bullseye.id_rsa.pub
```

Boot with the generated image and SSH key:

```bash
qemu-system-x86_64 \
    -kernel bzImage \
    -append "console=ttyS0 root=/dev/sda earlyprintk=serial net.ifnames=0 nokaslr" \
    -drive file=bullseye.img,format=raw \
    -net user,host=10.0.2.10,hostfwd=tcp:127.0.0.1:10021-:22 \
    -net nic,model=e1000 \
    -serial stdio \
    -nographic \
    -m 2G \
    -smp 2 \
    -cpu host -enable-kvm

# Connect from host:
ssh -i bullseye.id_rsa -p 10021 root@localhost
```

---

## Testing BPF Programs in QEMU

For BPF programs to work in the VM, the kernel must have:

```
CONFIG_BPF_SYSCALL=y
CONFIG_BPF_JIT=y
CONFIG_DEBUG_INFO_BTF=y     # required for vmlinux BTF
CONFIG_DEBUG_INFO=y
```

Verify BTF is present after booting:

```bash
# Inside VM
ls -la /sys/kernel/btf/vmlinux    # must exist and be non-empty
bpftool btf dump file /sys/kernel/btf/vmlinux | head -20
```

If `/sys/kernel/btf/vmlinux` is missing, the kernel was built without `CONFIG_DEBUG_INFO_BTF=y`. Rebuild with that option enabled.

For `bpftool` inside the VM, either copy the binary from the host or build it:

```bash
# On host, inside kernel source tree:
make -C tools/bpf/bpftool
# Copy the resulting bpftool binary into the shared directory
```

---

## Kernel Boot Options for Debugging

Add these to the `-append` string as needed:

| Option | Effect |
|---|---|
| `nokaslr` | Disable KASLR; addresses match `/proc/kallsyms` and debug symbols |
| `panic=1` | Reboot automatically 1 second after a kernel panic |
| `oops=panic` | Treat oops (non-fatal bug) as a fatal panic; forces a reboot |
| `initcall_debug` | Log all initcall invocations during boot (verbose) |
| `kgdboc=ttyS1,115200 kgdbwait` | Enable KGDB on second serial port, wait for debugger |
| `memmap=64M$0x40000000` | Reserve 64MB at 1GB for custom memory experiments |
| `debug` | Enable extra kernel debug messages |
| `earlyprintk=serial,ttyS0,115200` | Print kernel messages even before the console driver initializes |
| `sysrq_always_enabled=1` | Enable SysRq unconditionally (useful for inducing controlled crashes) |

A typical debugging command line:

```bash
-append "console=ttyS0 root=/dev/sda rw nokaslr oops=panic panic=5 earlyprintk=serial"
```

---

## Speeding Up Iteration

### QEMU snapshots

Snapshots save the complete VM state (CPU registers, RAM, disk) and restore it in under a second. Use them to avoid booting from scratch every iteration:

```bash
# Use a qcow2 image (supports snapshots; raw does not)
qemu-img convert -f raw rootfs.img -O qcow2 rootfs.qcow2

# Boot with qcow2 image
qemu-system-x86_64 \
    -kernel bzImage \
    -append "console=ttyS0 root=/dev/sda rw nokaslr" \
    -drive file=rootfs.qcow2,format=qcow2 \
    -serial stdio -nographic -m 1G -cpu host -enable-kvm -smp 2 \
    -monitor telnet:127.0.0.1:4444,server,nowait    # management console

# In a separate terminal, connect to the QEMU monitor:
telnet 127.0.0.1 4444

# Inside the monitor:
(qemu) savevm clean-boot    # save snapshot named "clean-boot"
(qemu) loadvm clean-boot    # restore it instantly
(qemu) info snapshots       # list all snapshots
```

### kexec: reload kernel without full reboot

`kexec` loads a new kernel into memory and switches to it without going through firmware and BIOS initialization. Boot time drops from ~10 seconds to ~2 seconds:

```bash
# Inside the VM (requires kexec-tools installed)
kexec -l /mnt/host/bzImage --append="console=ttyS0 root=/dev/sda rw nokaslr"
kexec -e    # execute: switch to the new kernel immediately
```

The kernel must be built with `CONFIG_KEXEC=y`.

### Overlay disk for read-only base images

Keep a pristine base image and layer changes on top with a qcow2 backing file. Reset to a clean state by deleting the overlay:

```bash
# Create overlay (changes go here; base image is untouched)
qemu-img create -f qcow2 -b rootfs.qcow2 -F qcow2 overlay.qcow2

# Boot using the overlay
qemu-system-x86_64 ... -drive file=overlay.qcow2,format=qcow2

# Reset to clean state:
rm overlay.qcow2
qemu-img create -f qcow2 -b rootfs.qcow2 -F qcow2 overlay.qcow2
```
