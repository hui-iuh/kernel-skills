# Subsystem-Specific Patch Submission Rules

## Universal Rules (Apply to All Subsystems)

Before reading the subsystem-specific sections, internalize these rules. They apply everywhere in the kernel:

1. **Run `scripts/checkpatch.pl --strict` on every patch before sending.** No new checkpatch errors are acceptable in any subsystem. Warnings require judgment; errors require fixing.

2. **Run `scripts/get_maintainer.pl` on every patch.** Never guess the mailing list or maintainer. Always use the output of this script to build your `--to` and `--cc` list.

3. **One logical change per patch in a series.** Each patch should be independently understandable and, ideally, independently compilable. Reviewers should be able to review each patch in isolation.

4. **Patches must apply cleanly to the maintainer's current tree tip.** Rebase on the latest state of the target tree before sending. Patches that don't apply are immediately returned.

5. **No whitespace errors.** Trailing whitespace, mixed tabs/spaces, and Windows line endings are caught by checkpatch. Fix them all.

6. **Follow the code style of the surrounding file.** Do not reformat code you are not modifying. If the file uses 4-space indentation (rare but exists in some areas), match it. Use `clang-format` only if the subsystem explicitly uses it.

7. **Document why, not what.** The diff shows *what* changed. The commit message must explain *why* the change was necessary. "Fix a bug" is not an adequate commit message.

8. **Never add useless inline comments.** Comments that restate what the code obviously does add noise. Comment on non-obvious behavior, locking invariants, hardware quirks, and algorithmic choices.

---

## BPF Subsystem

### Trees and Mailing List

| Resource | Location |
|---------|---------|
| Fixes tree | `git://git.kernel.org/pub/scm/linux/kernel/git/bpf/bpf.git` |
| Features tree | `git://git.kernel.org/pub/scm/linux/kernel/git/bpf/bpf-next.git` |
| Mailing list | `bpf@vger.kernel.org` |
| Patchwork | `https://patchwork.kernel.org/project/netdevbpf/` |
| lore | `https://lore.kernel.org/bpf/` |

### Maintainers

- Alexei Starovoitov (`ast@kernel.org`) — co-creator, verifier
- Daniel Borkmann (`daniel@iogearbox.net`) — co-maintainer, runtime
- Andrii Nakryiko (`andrii@kernel.org`) — libbpf, BTF, BPF skeleton

CC all three plus the mailing list for any non-trivial BPF change.

### Subject Prefixes

```
[PATCH bpf]       — bug fix targeting the bpf (fixes) tree
[PATCH bpf-next]  — new feature or cleanup targeting bpf-next
```

### Test Requirements

**BPF patches that add or modify BPF functionality MUST include tests in `tools/testing/selftests/bpf/`.** This is a hard requirement, not a suggestion.

```bash
# Build the selftests
make -C tools/testing/selftests/bpf

# Run all BPF selftests
make -C tools/testing/selftests/bpf run_tests

# Run a specific test
./tools/testing/selftests/bpf/test_progs -t test_name

# Run with verbose output
./tools/testing/selftests/bpf/test_progs -v -t test_name
```

BPF CI runs automatically on patches sent to the mailing list and posts results back to the thread. You can track CI status at `https://github.com/kernel-patches/bpf`. If CI fails on your patch, fix the failure before expecting a review.

### BPF-Specific Style Rules

- **License**: BPF programs (`.bpf.c` files) must use `GPL-2.0-only` or dual `GPL-2.0-only OR BSD-2-Clause` / `GPL-2.0-only OR BSD-3-Clause` SPDX identifiers. Mixed-license BPF programs allow using them with non-GPL loaders.
- **Unknown flags**: Use `bpf_check_uarg_tail_zero()` to reject unknown flags in new uAPI. This ensures forward compatibility.
- **Verifier changes**: Any change to the BPF verifier (`kernel/bpf/verifier.c`) requires extensive test coverage demonstrating the exact cases being handled. The verifier is safety-critical; maintainers review these changes with extreme care.
- **BPF helper additions**: New BPF helpers require documentation in `include/uapi/linux/bpf.h` (the doc comment above the `__BPF_FUNC_MAPPER` entry), an implementation, and a selftest.
- **Map type additions**: New map types require a `struct bpf_map_ops` implementation, selftests, and usually a libbpf wrapper.
- **libbpf changes**: Changes to libbpf (`tools/lib/bpf/`) follow semantic versioning. New public API additions must be listed in `tools/lib/bpf/libbpf.map`.

### BPF Kernel vs. BPF Userspace Patches

BPF development spans both kernel code and userspace tooling (libbpf, bpftool). Both go through the same bpf/bpf-next trees and the same mailing list. Include both kernel and libbpf changes in the same patch series when they are coupled.

---

## Networking (net / net-next)

### Trees and Mailing List

| Resource | Location |
|---------|---------|
| Fixes tree | `git://git.kernel.org/pub/scm/linux/kernel/git/netdev/net.git` |
| Features tree | `git://git.kernel.org/pub/scm/linux/kernel/git/netdev/net-next.git` |
| Mailing list | `netdev@vger.kernel.org` |
| Patchwork | `https://patchwork.kernel.org/project/netdevbpf/` |
| lore | `https://lore.kernel.org/netdev/` |

### Maintainers

- Jakub Kicinski (`kuba@kernel.org`) — primary maintainer
- David S. Miller (`davem@davemloft.net`) — co-maintainer
- Paolo Abeni (`pabeni@redhat.com`) — co-maintainer

### Subject Prefixes

```
[PATCH net]       — bug fix for the net (fixes) tree
[PATCH net-next]  — new feature or cleanup for net-next
```

### Test Requirements

```bash
# Run the networking selftests
make -C tools/testing/selftests/net/ run_tests

# Or run specific tests
./tools/testing/selftests/net/tcp_mmap
```

For significant protocol changes, include packetdrill test results. For driver changes, include results from the relevant hardware.

### checkpatch Strictness

The netdev maintainers are particularly strict about checkpatch. Run:

```bash
./scripts/checkpatch.pl --strict 0001-my-patch.patch
```

No new `CHECK:` items should be introduced, not just errors and warnings. The netdev bot will run checkpatch on your submitted patches and post the results to the thread automatically.

### Netdev-Specific Style Rules

- **Network drivers**: New drivers must implement `ethtool_ops` for statistics and link settings. Use `netif_napi_add()` for NAPI setup.
- **ndo_ops ordering**: Entries in `net_device_ops` structs must follow the ordering defined in `include/linux/netdevice.h`. checkpatch will catch violations.
- **skb handling**: Use `skb_put()`, `skb_push()`, `skb_pull()`, `skb_reserve()` correctly. Never directly manipulate `skb->data` and `skb->len`.
- **Memory barriers**: Network code runs on SMP and involves DMA. Be explicit about memory ordering requirements in commit messages.
- **`netdev_err()` / `netdev_info()`**: Use device-aware logging macros instead of `pr_err()` in driver code.
- **Submission window**: netdev maintainers announce on the mailing list when net-next is closed for the merge window. Watch for these announcements. Sending to a closed tree wastes everyone's time.

---

## Memory Management (mm)

### Trees and Mailing List

| Resource | Location |
|---------|---------|
| Primary tree | `git://git.kernel.org/pub/scm/linux/kernel/git/akpm/mm.git` |
| Unstable/next | `mm-unstable` branch in the same repo |
| Mailing list | `linux-mm@kvack.org` (NOTE: kvack.org, NOT vger.kernel.org) |
| lore | `https://lore.kernel.org/linux-mm/` |

### Maintainer

- Andrew Morton (`akpm@linux-foundation.org`) — sole tree maintainer

CC `linux-mm@kvack.org` and `akpm@linux-foundation.org` for all MM patches. The mailing list is on kvack.org, not vger — do not confuse them.

### Subject Prefixes

```
[PATCH mm]         — fix or cleanup for mm tree
[PATCH mm-stable]  — stable-targeted fix
```

Andrew's workflow is unique: he applies patches directly to his `mm.git` tree from the mailing list, often without creating a dedicated -next tree. New features go into `mm-unstable`.

### Test Requirements

For significant MM changes, include results from:
- **LTP (Linux Test Project)** memory management tests
- **mmtests**: `https://github.com/gormanlab/mmtests` — the standard MM performance and correctness test suite
- **Will it cause OOM regressions?** Test with memory pressure scenarios.

### MM-Specific Style Rules

- **Changelog verbosity**: Andrew is known for requiring very specific, detailed changelogs. "Fix a bug" is never acceptable. Describe the exact memory corruption, OOM scenario, or performance regression being fixed.
- **Allocation flags**: Use the correct GFP flags. `GFP_KERNEL` in contexts that can sleep, `GFP_ATOMIC` in interrupt context. Justify unusual flag combinations in the commit message.
- **Page refcounting**: Be precise about `get_page()`/`put_page()` semantics. Refcount bugs are subtle and dangerous.
- **NUMA awareness**: If your change affects allocation policy, test on NUMA hardware or with `numactl`.
- **Huge pages**: Changes affecting THP (Transparent Huge Pages) or hugetlbfs need testing with `vm.nr_hugepages` set.

---

## Filesystems

### VFS and Individual Filesystems

Filesystem development is split between:
- **VFS layer** (`fs/` core, `include/linux/fs.h`): Changes go to `linux-fsdevel@vger.kernel.org`, maintained by Christian Brauner and Al Viro.
- **Individual filesystems**: Each has its own mailing list.

| Filesystem | Mailing List | Maintainer(s) |
|-----------|-------------|--------------|
| ext4 | `linux-ext4@vger.kernel.org` | Ted Ts'o, Andreas Dilger |
| XFS | `linux-xfs@vger.kernel.org` | Darrick Wong, Dave Chinner |
| Btrfs | `linux-btrfs@vger.kernel.org` | David Sterba |
| NFS | `linux-nfs@vger.kernel.org` | Anna Schumaker, Trond Myklebust |
| CIFS/SMB | `linux-cifs@vger.kernel.org` | Steve French |
| erofs | `linux-erofs@lists.ozlabs.org` | Gao Xiang |

### Test Requirements

Filesystem patches almost always require **xfstests** (also called fscheck) results:

```bash
# Clone xfstests
git clone https://git.kernel.org/pub/scm/fs/xfs/xfstests-dev.git

# Build and run against your filesystem
cd xfstests-dev
make
./check -f ext4 tests/generic/001
```

For XFS changes, xfstests results are effectively mandatory. For ext4, they are strongly expected. For VFS changes, run tests against multiple filesystems.

### Filesystem-Specific Style Rules

- **Error handling**: Filesystem code has strict requirements around error paths. Every allocation, I/O operation, and lock acquisition must have a correct error path that releases all resources.
- **Journal/transaction handling**: For journaling filesystems (ext4, XFS, btrfs), changes inside transactions must be carefully reviewed. Document what journal credits are required.
- **Locking order**: Filesystems have complex lock hierarchies (inode lock, directory lock, journal lock, etc.). Document lock ordering changes and check for deadlock potential.
- **VFS interface compliance**: Implementations of `inode_operations`, `file_operations`, and `super_operations` must correctly implement the VFS contracts documented in `Documentation/filesystems/vfs.rst`.

---

## General Submission Checklist

Use this checklist before sending any patch to any subsystem:

```
[ ] git rebase on the latest tip of the target tree
[ ] scripts/checkpatch.pl --strict on all patches — zero errors
[ ] scripts/get_maintainer.pl — correct To: and Cc: list built
[ ] Subsystem-specific tests pass (selftests, xfstests, mmtests, etc.)
[ ] Cover letter written (for 2+ patch series)
[ ] Subject prefix matches target tree ([PATCH net], [PATCH bpf-next], etc.)
[ ] Each commit message answers: what problem, what fix, why this approach
[ ] Fixes: tag present (if fixing a specific commit)
[ ] Cc: stable@vger.kernel.org present (if fix is stable-worthy)
[ ] Signed-off-by present on every patch
[ ] git send-email --dry-run shows correct recipients
[ ] No debugging artifacts (printks, commented-out code, TODO left in)
[ ] Build tested: make C=1 (sparse) for at least x86_64
[ ] Cross-compile tested if touching architecture-specific code
```
