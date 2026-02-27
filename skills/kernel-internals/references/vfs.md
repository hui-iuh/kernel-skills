# VFS (Virtual File System) Internals

## VFS Object Hierarchy

```
super_block    — one per mounted filesystem instance
    ↓ contains
inode          — one per file (not per open fd); metadata only
    ↓ referenced by
dentry         — one per path component; maps name → inode
    ↓ referenced by
file           — one per open file descriptor; per-process position
```

## `super_block` — Filesystem Instance

```c
struct super_block {
    unsigned long s_blocksize;      // block size in bytes
    unsigned char s_blocksize_bits;
    unsigned long long s_maxbytes;  // max file size
    struct file_system_type *s_type;
    const struct super_operations *s_op;  // fs operations
    struct dentry *s_root;         // root dentry
    struct list_head s_inodes;     // all inodes in this sb
    void *s_fs_info;               // filesystem private data
    // ... many more fields
};

// Registering a filesystem
static struct file_system_type my_fs_type = {
    .name = "myfs",
    .mount = myfs_mount,      // called on mount
    .kill_sb = myfs_kill_sb,  // called on umount
    .owner = THIS_MODULE,
};
register_filesystem(&my_fs_type);
```

## `inode` — File Metadata

```c
struct inode {
    umode_t i_mode;       // file type and permissions (S_IFREG, S_IFDIR, etc.)
    kuid_t  i_uid;
    kgid_t  i_gid;
    loff_t  i_size;       // file size in bytes
    struct timespec64 i_atime, i_mtime, i_ctime;  // timestamps
    unsigned long i_ino;  // inode number
    nlink_t i_nlink;      // hard link count
    dev_t   i_rdev;       // for device files: device number
    struct address_space *i_mapping;  // page cache
    const struct inode_operations *i_op;  // inode ops
    const struct file_operations *i_fop;  // file ops (default for new files)
    struct super_block *i_sb;
    void *i_private;      // filesystem private data
    // ...
};

// Check file type from mode
S_ISREG(inode->i_mode)   // regular file
S_ISDIR(inode->i_mode)   // directory
S_ISLNK(inode->i_mode)   // symbolic link
S_ISCHR(inode->i_mode)   // character device
S_ISBLK(inode->i_mode)   // block device
S_ISFIFO(inode->i_mode)  // pipe/FIFO
S_ISSOCK(inode->i_mode)  // socket

// Allocate a new inode
struct inode *inode = new_inode(sb);
inode_init_owner(&init_user_ns, inode, dir, mode);

// Mark inode dirty (triggers writeback)
mark_inode_dirty(inode);

// Inode reference counting
igrab(inode);   // increment refcount
iput(inode);    // decrement refcount (may free)
```

## `dentry` — Directory Entry Cache

Dentries cache the mapping from name to inode. They are the primary target of the dcache (dentry cache).

```c
struct dentry {
    struct dentry *d_parent;    // parent directory
    struct qstr d_name;         // name component (with hash)
    struct inode *d_inode;      // NULL for negative dentries
    const struct dentry_operations *d_op;
    struct super_block *d_sb;
    void *d_fsdata;             // filesystem private data
    // ...
};

// Lookup a name in a directory
struct dentry *lookup_one_len(const char *name, struct dentry *base, int len);

// Get dentry for a file (increases refcount)
struct dentry *dget(struct dentry *dentry);
void dput(struct dentry *dentry);  // release

// Path resolution
struct path {
    struct vfsmount *mnt;
    struct dentry *dentry;
};
kern_path("/proc/self/exe", LOOKUP_FOLLOW, &path);
path_put(&path);  // release
```

## `file` — Open File Descriptor

```c
struct file {
    struct path f_path;          // dentry + mount
    struct inode *f_inode;       // shortcut: f_path.dentry->d_inode
    const struct file_operations *f_op;
    spinlock_t f_lock;
    loff_t f_pos;               // current file position (for lseek/read/write)
    unsigned int f_flags;       // O_RDONLY, O_WRONLY, O_NONBLOCK, etc.
    fmode_t f_mode;             // FMODE_READ, FMODE_WRITE
    void *private_data;         // driver/fs private data (commonly used)
    // ...
};

// Get file from fd (with reference)
struct file *f = fget(fd);
// ... use f ...
fput(f);  // release reference

// Read/write via VFS
kernel_read(file, buf, count, &pos);
kernel_write(file, buf, count, &pos);
```

## File Operations

```c
static const struct file_operations my_fops = {
    .owner          = THIS_MODULE,
    .open           = my_open,
    .release        = my_release,
    .read           = my_read,
    .write          = my_write,
    .read_iter      = my_read_iter,   // preferred over .read
    .write_iter     = my_write_iter,  // preferred over .write
    .unlocked_ioctl = my_ioctl,
    .compat_ioctl   = my_compat_ioctl,
    .mmap           = my_mmap,
    .poll           = my_poll,
    .llseek         = my_llseek,
    .fsync          = my_fsync,
};

// Read callback signature
static ssize_t my_read(struct file *file, char __user *buf,
                       size_t count, loff_t *ppos)
{
    char kbuf[] = "hello\n";
    if (copy_to_user(buf, kbuf, sizeof(kbuf)))
        return -EFAULT;
    *ppos += sizeof(kbuf);
    return sizeof(kbuf);
}
```

## Address Space and Page Cache

```c
struct address_space {
    struct inode *host;              // owner inode
    struct xarray i_pages;           // page cache: page index → struct page
    const struct address_space_operations *a_ops;
    // ...
};

static const struct address_space_operations my_aops = {
    .readpage    = my_readpage,     // fill one page from backing store
    .readahead   = my_readahead,    // fill multiple pages
    .writepage   = my_writepage,    // write one page to backing store
    .writepages  = my_writepages,   // write multiple pages
    .dirty_folio = my_dirty_folio,  // mark folio dirty (5.16+)
    .write_begin = my_write_begin,  // prepare for write
    .write_end   = my_write_end,    // finalize write
};

// Find a page in the page cache
struct page *page = find_get_page(inode->i_mapping, index);
if (page) {
    // page is locked and refcounted
    put_page(page);
}
```

## Userspace Memory Access

```c
#include <linux/uaccess.h>

// Copy data from userspace (returns 0 on success, bytes not copied on failure)
if (copy_from_user(kbuf, ubuf, size)) return -EFAULT;

// Copy data to userspace
if (copy_to_user(ubuf, kbuf, size)) return -EFAULT;

// Single values
u32 val;
if (get_user(val, (u32 __user *)uptr)) return -EFAULT;
if (put_user(val, (u32 __user *)uptr)) return -EFAULT;

// String copy from user (null-terminated)
long len = strncpy_from_user(kbuf, ubuf, max_len);
if (len < 0) return -EFAULT;  // len is error if negative

// Check if userspace pointer is accessible
if (!access_ok(ubuf, size)) return -EFAULT;
```

**Key rule:** Never dereference a `__user` pointer directly. Always use `copy_from_user`, `copy_to_user`, `get_user`, or `put_user`. Sparse (the static checker) will warn about violations.

## procfs and sysfs

```c
// procfs entry
#include <linux/proc_fs.h>

static struct proc_dir_entry *my_proc_entry;

// seq_file interface (preferred for /proc files)
static int my_proc_show(struct seq_file *m, void *v)
{
    seq_printf(m, "my_value: %d\n", my_value);
    return 0;
}

static int my_proc_open(struct inode *inode, struct file *file)
{
    return single_open(file, my_proc_show, NULL);
}

static const struct proc_ops my_proc_fops = {
    .proc_open    = my_proc_open,
    .proc_read    = seq_read,
    .proc_lseek   = seq_lseek,
    .proc_release = single_release,
};

my_proc_entry = proc_create("my_entry", 0444, NULL, &my_proc_fops);
proc_remove(my_proc_entry);  // cleanup
```
