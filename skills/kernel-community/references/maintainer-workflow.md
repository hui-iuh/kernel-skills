# Maintainer Workflow and Kernel Development Process

## The Tree Hierarchy

Linux kernel development is organized around a hierarchy of git repositories:

```
Developer branches
       |
       v
Subsystem trees (e.g., net, net-next, bpf, bpf-next, mm, ...)
       |
       v
linux-next (daily integration, maintained by Stephen Rothwell)
       |
       v
Linus's mainline (torvalds/linux)
       |
       v
Stable trees (5.15.y, 6.1.y, 6.6.y, ...)
```

Each layer serves a distinct purpose. Understanding where your patch should enter this hierarchy is fundamental to getting it accepted.

---

## The Release Cycle in Detail

The kernel uses a time-based release cycle of roughly 9–10 weeks. All dates are approximate and Linus decides the actual timing.

### Phase 1: Merge Window (Weeks 1–2)

Begins immediately after a stable release (e.g., v6.8 is released). Linus accepts pull requests from subsystem maintainers. These PRs contain everything accumulated in the -next trees since the previous merge window closed.

- **Who sends PRs**: Subsystem maintainers (e.g., Jakub Kicinski for netdev, Alexei Starovoitov for BPF)
- **What's included**: New features, significant refactoring, anything merged to the -next tree in the preceding cycle
- **What's NOT included**: Individual patch submissions go to subsystem trees first, not directly to Linus
- **Duration**: Approximately 2 weeks, ending with rc1

During the merge window, subsystem maintainers are typically not reviewing new patches — they are busy preparing and sending pull requests.

### Phase 2: Stabilization / rc cycle (Weeks 3–9)

After rc1 is released, the merge window closes. Only bug fixes are accepted into mainline.

- **rc1**: First release candidate. Feature freeze. Subsystem -next trees reopen for the *next* cycle's features.
- **rc2–rc6**: Weekly releases. Mostly regression fixes and driver fixes.
- **rc7–rc8**: If Linus extends the cycle, rc7 or rc8 indicates more fixes were needed.
- **Final release**: When Linus is satisfied with stability, he releases v6.X+1 and the cycle restarts.

During the rc cycle, maintainers *do* review feature patches for the **next** cycle, applying them to their -next trees. Your v6.9 feature can be merged to `net-next` during the v6.8-rc cycle — it just won't reach mainline until the next merge window.

### Practical Timeline Example

```
Day 0:   v6.8 released. Merge window opens.
Day 14:  v6.9-rc1 released. Merge window closes.
         net-next and bpf-next reopen for new features.
Day 21:  v6.9-rc2
Day 28:  v6.9-rc3
Day 35:  v6.9-rc4
Day 42:  v6.9-rc5
Day 49:  v6.9-rc6
Day 56:  v6.9-rc7 (sometimes extended to rc8)
Day 63:  v6.9 released. Merge window opens for v6.10.
```

---

## linux-next: The Integration Tree

`linux-next` (https://git.kernel.org/pub/scm/linux/kernel/git/next/linux-next.git) is an integration tree maintained by Stephen Rothwell. Every working day, all active subsystem trees are merged into linux-next in a scripted process.

### Why linux-next Matters

- **Integration testing**: Conflicts between subsystem trees surface in linux-next before they reach Linus. This is where merge conflicts are resolved.
- **Testing ground**: Running your development environment on linux-next exposes your code to patches from all other subsystems simultaneously.
- **Patch acceptance bar**: In some subsystems, patches that haven't been tested against linux-next may be rejected or delayed.

### Using linux-next

```bash
# Add linux-next as a remote
git remote add linux-next \
  https://git.kernel.org/pub/scm/linux/kernel/git/next/linux-next.git

# Fetch
git fetch linux-next

# Check if your branch applies cleanly on today's linux-next
git rebase linux-next/master

# Or just check for conflicts without rebasing
git merge-tree $(git merge-base HEAD linux-next/master) HEAD linux-next/master
```

linux-next is reset and rebuilt from scratch every day. Do not base long-term work on linux-next tags — use the subsystem trees instead.

---

## Subsystem Trees

Each subsystem maintainer maintains one or two git trees. The pattern is:

- **fixes tree** (often named after the subsystem, e.g., `net`, `bpf`): accepts only bug fixes during the current release cycle. Linus pulls this during the rc cycle.
- **next tree** (e.g., `net-next`, `bpf-next`): accepts new features and non-urgent work. Linus pulls this during the merge window.

### Key Subsystem Trees

| Subsystem | Fixes Tree | Next Tree | Maintainer |
|-----------|-----------|-----------|-----------|
| Networking | git.kernel.org/.../davem/net.git | net-next.git | Jakub Kicinski, David Miller |
| BPF | git.kernel.org/.../bpf/bpf.git | bpf-next.git | Alexei Starovoitov, Daniel Borkmann |
| Memory Management | git.kernel.org/.../akpm/mm.git | mm-unstable.git | Andrew Morton |
| Block layer | git.kernel.org/.../axboe/linux-block.git | — | Jens Axboe |
| ARM | git.kernel.org/.../arm/linux-2.6.git | — | Russell King |

Find the tree for any subsystem by looking at the `T:` field in `MAINTAINERS` for the files you changed.

### Cloning a Subsystem Tree for Development

```bash
# Clone net-next as your base for networking feature work
git clone \
  https://git.kernel.org/pub/scm/linux/kernel/git/netdev/net-next.git

# Or add as a remote to an existing clone
git remote add net-next \
  https://git.kernel.org/pub/scm/linux/kernel/git/netdev/net-next.git
git fetch net-next
git checkout -b my-feature net-next/main
```

---

## Choosing the Right Tree for Your Patch

This is one of the most common mistakes for new contributors. The subject prefix in your patch (`[PATCH net]` vs `[PATCH net-next]`) tells the maintainer which tree you are targeting.

| Patch type | Target tree | Subject prefix |
|-----------|------------|----------------|
| Bug fix for code in current release | Fixes tree (e.g., `net`) | `[PATCH net]` |
| New feature or non-urgent cleanup | Next tree (e.g., `net-next`) | `[PATCH net-next]` |
| Fix for a bug introduced in -next | Next tree | `[PATCH net-next]` |
| Fix needed in stable releases | Fixes tree + `Cc: stable@vger.kernel.org` | `[PATCH net]` |

**During the merge window**: Only send to -next trees. The fixes trees are temporarily frozen while pull requests are being prepared.

**After rc1 through final release**:
- Bug fixes → fixes tree
- New features → next tree (but they won't reach mainline until next cycle)

**When unsure**: Ask on the mailing list, or look at what type of commits are recently appearing in the tree.

---

## Finding the Right Tree with get_maintainer.pl

```bash
# Find maintainers and the git tree for a file
./scripts/get_maintainer.pl --git-blame net/ipv4/tcp.c

# For a generated patch
./scripts/get_maintainer.pl --git-blame 0001-my-fix.patch
```

The output includes lines like:

```
T: git git://git.kernel.org/pub/scm/linux/kernel/git/netdev/net-next.git
```

This is the `T:` field from `MAINTAINERS`. It tells you the git tree where this code is maintained.

---

## patchwork.kernel.org: Patch Tracking

Patchwork is a web-based patch tracking system. Maintainers use it to manage their review queue and track which patches have been applied.

### Patch States

| State | Meaning |
|-------|---------|
| **New** | Received by the list, awaiting review |
| **Under Review** | A maintainer or reviewer is looking at it |
| **Accepted** | Applied to the maintainer's tree |
| **Rejected** | Maintainer declined; check the thread for the explanation |
| **Superseded** | A newer version (v2, v3) was sent, replacing this one |
| **Not Applicable** | Patch is no longer relevant (fixed elsewhere, wrong tree, etc.) |
| **Deferred** | Patch is on hold for a later cycle |
| **Changes Requested** | Reviewer asked for changes before it can be accepted |

### Checking Your Patch Status

After sending a patch, check patchwork after a day or two:
- `https://patchwork.kernel.org/project/netdevbpf/` for net/bpf patches
- Search by your email address or subject string

When you send a v2, mark the v1 as "Superseded" on patchwork (if you have a patchwork account).

---

## Verifying Your Patch Was Applied

After a maintainer applies your patch, verify it made it into their tree:

```bash
# Check linux-next
git fetch linux-next
git log --oneline linux-next/master | grep "your subject keyword"

# Check a specific subsystem tree
git fetch net-next
git log --oneline net-next/main | grep "your subject keyword"

# Search by your name
git log --oneline --author="Your Name" linux-next/master
```

Once in linux-next, your patch will typically reach Linus's mainline at the next merge window. After that, it will appear in:
- `torvalds/linux` mainline
- Subsequent stable release updates (if it had a `Fixes:` tag or was explicitly backported)

---

## The Complete Patch Lifecycle

```
1. You write the patch on a topic branch based on the subsystem -next tree

2. You run checkpatch.pl, build-test, run relevant selftests

3. You generate patches with git format-patch and send with git send-email

4. The mailing list archives the email (visible on lore.kernel.org)
   Patchwork creates a tracking entry (state: New)

5. Reviewers respond with feedback; you address comments and send vN

6. Maintainer applies the patch to their staging branch
   Patchwork state → Accepted

7. Maintainer's tree is included in the next linux-next daily build
   Integration testing happens; build bots run; regressions caught here

8. Merge window opens; maintainer sends pull request to Linus

9. Linus pulls the subsystem tree; patch enters mainline

10. Downstream distributions pick it up in their kernel packages

11. If the patch has Fixes: + Cc: stable, stable maintainers backport it
    to relevant stable/LTS branches
```

From step 3 to step 9 typically takes 6–12 weeks for a clean feature patch, or 1–4 weeks for a critical bug fix.
