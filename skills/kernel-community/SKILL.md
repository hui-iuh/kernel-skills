# Kernel Community Skill

## When This Skill Applies

This skill is active whenever you are:

- Preparing patches for submission to the Linux kernel mailing lists
- Submitting patches to LKML, netdev, bpf, or any subsystem mailing list
- Responding to maintainer or reviewer feedback on submitted patches
- Reading patch discussion threads on lore.kernel.org
- Tracking patch status on patchwork.kernel.org
- Revising and resubmitting patch series (v2, v3, etc.)
- Understanding the kernel development workflow and release cycle

---

## How Linux Kernel Development Works

### The Tree Hierarchy

Linux kernel development flows through a series of git trees:

1. **Subsystem trees** — Each maintainer maintains one or more git trees for their subsystem (e.g., `net`, `net-next`, `bpf`, `bpf-next`, `mm`). Patches are first applied here after review on the mailing list.
2. **linux-next** — An integration tree maintained by Stephen Rothwell. Every working day, all active subsystem trees are merged into linux-next. This is where integration conflicts are caught before they reach Linus. Test your patches against linux-next when possible.
3. **Linus's mainline** — `torvalds/linux` on kernel.org. Linus pulls from subsystem trees during the merge window.

### The Release Cycle

The Linux kernel follows a roughly 9–10 week release cycle:

- **Merge window (2 weeks)**: Opens immediately after a stable release (e.g., v6.X). Linus accepts pull requests from subsystem maintainers containing new features accumulated in -next trees. This is the only time new features enter mainline.
- **rc1**: Linus releases the first release candidate, closing the merge window. From this point, only bug fixes are accepted.
- **rc2 through rc7/rc8**: Weekly release candidates. Only regression fixes and critical bug fixes are accepted. Most subsystems stop accepting feature patches for the next cycle during this period.
- **Final release (v6.X+1)**: Linus releases the next stable version and the merge window opens again.

**Practical implication**: If you have a new feature, it must reach the subsystem's `-next` tree before the merge window closes. If you miss a window, your feature waits another ~10 weeks.

---

## Reading Mailing Lists and Tracking Patches

### lore.kernel.org

The canonical, searchable archive for all kernel mailing lists. Every subsystem list has a dedicated URL:

- `https://lore.kernel.org/bpf/` — BPF development
- `https://lore.kernel.org/netdev/` — Networking
- `https://lore.kernel.org/linux-mm/` — Memory management
- `https://lore.kernel.org/linux-kernel/` — LKML (general)
- `https://lore.kernel.org/linux-fsdevel/` — Filesystems

Each message has a stable permalink containing its message-id, which you can use with the `b4` tool to fetch and apply patches. Use the search interface to find discussions by subject, author, or content.

### patchwork.kernel.org

Patchwork tracks the status of patches sent to mailing lists. Maintainers use it to manage their review queue. Patch states include:

- **New** — Patch received, not yet reviewed
- **Under Review** — Maintainer is looking at it
- **Accepted** — Applied to the maintainer's tree
- **Rejected** — Not accepted (check the thread for reasons)
- **Superseded** — A newer version (v2, v3) was submitted
- **Not Applicable** — Patch no longer relevant (e.g., already fixed upstream)

Relevant patchwork pages:
- `https://patchwork.kernel.org/project/netdevbpf/` — netdev and BPF patches
- `https://patchwork.kernel.org/project/linux-mm/` — MM patches

---

## Finding the Right Maintainers and Mailing Lists

### scripts/get_maintainer.pl

**Always run this script before sending any patch.** It reads the `MAINTAINERS` file and git blame output to determine the correct maintainers and mailing lists for your changes.

```bash
# Basic usage — pass the files you've changed
./scripts/get_maintainer.pl path/to/changed/file.c

# For a patch file
./scripts/get_maintainer.pl 0001-my-fix.patch

# Using git blame for more precise results
./scripts/get_maintainer.pl --git-blame path/to/changed/file.c
```

The output lists maintainers (`M:`), mailing lists (`L:`), and reviewers, formatted for direct use with `git send-email --cc-cmd`. Never guess the mailing list — always run this script.

### The MAINTAINERS File

`MAINTAINERS` at the root of the kernel tree maps files and subsystems to their maintainers and resources. Key field types:

- `M:` — Maintainer name and email. Send patches to (or CC) this person.
- `L:` — Mailing list address. All patches for this subsystem go to this list.
- `F:` — File pattern. Glob patterns matching files owned by this entry (e.g., `F: net/ipv4/tcp*.c`).
- `T:` — Git tree URL. Where accepted patches land first.
- `S:` — Status (`Maintained`, `Supported`, `Odd Fixes`, `Orphan`, `Obsolete`).
- `B:` — Bug tracker URL.
- `W:` — Web page.

Always cross-reference `get_maintainer.pl` output with the `MAINTAINERS` file to understand which tree your patch will flow through.

---

## Patch Format Requirements

### Generating Patches with git format-patch

Use `git format-patch` to produce properly formatted patch emails. See `references/patch-format.md` for the complete workflow. Key points:

- Use `--cover-letter` for any series of 2 or more patches
- Use `-v2`, `-v3` etc. (or `--reroll-count=N`) for revised submissions
- Use `--subject-prefix` to specify the target tree

### Subject Prefix Conventions

The subject prefix tells maintainers which tree the patch targets and the patch's nature:

| Prefix | Meaning |
|--------|---------|
| `[PATCH net]` | Bug fix for the networking fixes tree |
| `[PATCH net-next]` | Feature/cleanup for net-next |
| `[PATCH bpf]` | Bug fix for the BPF fixes tree |
| `[PATCH bpf-next]` | Feature for bpf-next |
| `[RFC PATCH]` | Request for Comments — not ready for merge, seeking design feedback |
| `[PATCH v2 1/3]` | Second revision, first patch of a 3-patch series |
| `[PATCH net v3 2/4]` | Third revision targeting net tree, patch 2 of 4 |

Use `RFC` when you want feedback before committing to an implementation approach. Never send `RFC` patches and expect them to be merged as-is.

### Cover Letter Requirements

For any series of 2 or more patches, include a cover letter (`-v N 0/N`). The cover letter should contain:

- **Motivation**: Why this change is needed. What problem does it solve? What bug does it fix? What feature does it add?
- **Approach summary**: High-level description of the implementation strategy, especially if there were alternatives considered.
- **Testing done**: What tests were run. For BPF, mention selftest results. For networking, mention whether you ran netdev selftests. Include kernel version and hardware if relevant.
- **Changelog between versions**: Under a `Changes in vN:` heading, list what changed from the previous version, ideally with references to the reviewer comments that prompted each change.

---

## Inline Reply Etiquette on LKML

The Linux kernel mailing list has strict conventions for email replies. Violating them marks you as a newcomer and may result in your email being ignored.

- **Plain text only**: HTML email is not acceptable. Configure your mail client to send plain text. See `references/lkml-etiquette.md` for client-specific setup.
- **No top-posting**: Never reply above the quoted text. Reply below the specific section you are addressing (interleaved/inline style).
- **Trim aggressively**: Delete all quoted text that is not directly relevant to your reply. Do not quote the entire previous message. Do not include quoted signatures.
- **Reply below the quote**: Place your response immediately after the quoted text it addresses.
- **One point per paragraph**: Address each reviewer comment separately and clearly.
- **Be concise**: Maintainers are volunteers managing hundreds of emails per day.

---

## Review Tags

Tags are structured lines at the bottom of a commit message that record authorship, review, and provenance information. See `references/review-tags.md` for complete details.

Brief summary of the most important tags:

- `Signed-off-by:` — **Required on every patch.** Developer Certificate of Origin (DCO). Without this, the patch will not be accepted.
- `Reviewed-by:` — A reviewer has checked the patch for correctness. The author can add this to the next revision without asking the reviewer again.
- `Acked-by:` — A maintainer is OK with this patch going through another tree.
- `Tested-by:` — Someone ran the patch and confirmed it works.
- `Fixes:` — Links this patch to the commit that introduced the bug being fixed. Triggers stable tree consideration.
- `Cc: stable@vger.kernel.org` — Request backport to stable/LTS kernels.
- `Reported-by:` — Credit for the person who reported the bug.

---

## Running checkpatch.pl

**Run `scripts/checkpatch.pl` on every patch before sending.** It is a hard requirement in most subsystems.

```bash
# Check a generated patch file
./scripts/checkpatch.pl 0001-my-fix.patch

# Strict mode (required for some subsystems like netdev)
./scripts/checkpatch.pl --strict 0001-my-fix.patch

# Check staged changes directly
./scripts/checkpatch.pl --git HEAD
```

### Understanding checkpatch Output

- **ERROR**: Must fix. Maintainers will reject the patch.
- **WARNING**: Should fix. Some are mandatory (e.g., line length, trailing whitespace). Review each one carefully.
- **CHECK**: Style suggestions. Fixing these is good practice, especially `--strict` checks.

Common mandatory fixes:
- Trailing whitespace on any line
- Lines over 80–100 characters (context-dependent; use judgment)
- Missing blank line after declarations
- `printk` without log level (use `pr_err`, `pr_warn`, etc.)
- Incorrect `SPDX-License-Identifier` format

Some warnings can be legitimately ignored — for example, long lines in string literals that cannot be broken. When in doubt, fix the warning or add an explanation in the cover letter.

---

## Reference Files

Detailed guides are available in the `references/` directory:

- `references/patch-format.md` — Complete git format-patch workflow, commit message format, sending patches with git send-email
- `references/lkml-etiquette.md` — Email etiquette, client setup, inline reply style, using the b4 tool
- `references/review-tags.md` — Complete reference for all review and attribution tags
- `references/maintainer-workflow.md` — The kernel development timeline, subsystem trees, merge windows, patch lifecycle
- `references/subsystem-rules.md` — Subsystem-specific rules for BPF, networking, MM, and filesystems
