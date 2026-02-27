# Patch Format Reference

## The git format-patch Workflow

`git format-patch` converts commits into RFC 2822-formatted email files that can be sent directly to mailing lists. Each commit becomes one `.patch` file. Always work in a topic branch on top of the relevant upstream tree (e.g., `net-next/master` or `bpf-next/master`).

```bash
# Single patch from the most recent commit
git format-patch -1 HEAD

# Patch series: last 3 commits, with a cover letter (0000-cover-letter.patch)
git format-patch -3 HEAD --cover-letter

# Revised submission (v2): use --reroll-count to set the version number
git format-patch -3 HEAD --cover-letter --reroll-count=2

# Equivalent shorthand for v2
git format-patch -3 HEAD --cover-letter -v2

# With an explicit subject prefix for a specific tree
# (overrides the default [PATCH] prefix)
git format-patch -1 HEAD --subject-prefix="PATCH net-next"

# Combined: v3 of a series targeting bpf-next
git format-patch -5 HEAD --cover-letter -v3 --subject-prefix="PATCH bpf-next"

# Output to a specific directory
git format-patch -3 HEAD --cover-letter -o outgoing/
```

The `--reroll-count=N` (or `-vN`) flag adds `v2`, `v3`, etc. to the subject prefix automatically and inserts a `<!-- match-version-diff -->` marker placeholder in the cover letter for the changelog.

---

## Cover Letter Format

After running `git format-patch --cover-letter`, edit `0000-cover-letter.patch`. The generated template looks like:

```
From: Your Name <you@example.com>
Subject: [PATCH 0/3] *** SUBJECT HERE ***

*** BLURB HERE ***

Your Name (3):
  subsystem: fix the first thing
  subsystem: clean up the second thing
  subsystem: add the third thing

 path/to/file.c | 42 +++++++++++++-----
 1 file changed, 30 insertions(+), 12 deletions(-)
```

Replace `*** SUBJECT HERE ***` with a brief description of the series purpose. Replace `*** BLURB HERE ***` with the body of the cover letter.

### What to Write in the Cover Letter Body

A good cover letter answers these questions:

1. **Motivation**: What problem does this series solve? If fixing a bug, describe the bug and its impact. If adding a feature, explain the use case.
2. **Approach**: How does the series solve the problem? Mention design decisions or alternatives considered, especially if the approach is non-obvious.
3. **Testing**: What did you test? Be specific — which test suite, which hardware/configuration, which kernel version this was based on.
4. **Changelog** (for v2+): What changed from the previous version. See the revision workflow section below.

Example cover letter body:

```
This series fixes a race condition in the TCP retransmit timer that
can cause spurious retransmits when the sender receives a SACK that
partially covers the retransmit queue.

Patch 1 adds a helper to detect when CWR is set during a retransmit.
Patch 2 uses that helper to skip the fast retransmit path.
Patch 3 adds a selftest to prevent regressions.

Tested with packetdrill tests on x86_64 and arm64. All existing
TCP selftests pass.

Changes in v2:
- Drop patch 4 (unrelated cleanup, will send separately)
- Address Jakub's review: use READ_ONCE() in the helper (patch 1)
- Fix commit message typos (patch 2)
```

---

## Patch Subject Format

The subject of each patch (not the cover letter) must follow this structure:

```
[PATCH subsystem vN M/T] subsystem: component: short description
```

- `subsystem` — The target tree (`net`, `net-next`, `bpf`, `bpf-next`, etc.). Omit if using default `[PATCH]`.
- `vN` — Version number (`v2`, `v3`). Omit for initial submission.
- `M/T` — Patch number M of total T (`1/3`, `2/3`, `3/3`). Omit for single patches.
- `subsystem: component: short description` — The commit subject line. Use the subsystem and component naming convention from nearby commits in the file's history.

**Maximum 72 characters** for the subject line (the part after `] `). Subjects over 72 characters are truncated or rejected by some tools.

Examples:

```
[PATCH net-next v3 2/5] tcp: reduce retransmit timer when CWR is set
[PATCH bpf 1/2] bpf: fix null ptr deref in map_lookup_elem
[PATCH net] ipv6: fix use-after-free in ip6_dst_ifdown
[RFC PATCH net-next] tcp: prototype for zero-copy receive
[PATCH mm v2] mm/slub: avoid redundant kfree_rcu call during bulk free
```

Look at recent commits in the subsystem (`git log --oneline net/ipv4/tcp.c`) to match the naming style of the files you're modifying.

---

## Commit Message Body Format

Each patch's commit message body should tell a story in three acts:

### First Paragraph: The Problem

Describe what is broken or missing. Be specific. Include error messages, stack traces, or reproduction steps if relevant. Do not describe what the patch does — describe what is wrong.

```
When a TCP sender enters CWR (Congestion Window Reduced) state and
simultaneously has segments eligible for retransmission, the retransmit
timer fires at its normal interval instead of the reduced interval,
causing an unnecessary delay of up to one RTO in loss recovery.
```

### Second Paragraph: The Fix

Describe what the patch does and why that approach fixes the problem. If the fix is non-obvious, explain the reasoning.

```
Detect the CWR condition in tcp_retransmit_timer() and halve the RTO
when setting the next timer. This is safe because CWR only activates
after the sender has confirmed congestion, so the network is already
known to be under stress and the reduced timer is appropriate.
```

### Third Paragraph: Testing (optional but encouraged)

Briefly note what testing was done. For trivial fixes this can be omitted; for non-trivial changes it is important.

```
Tested with packetdrill retransmit tests. No regressions in netdev
selftests on x86_64.
```

### Tag Block

The bottom of the commit message contains structured tags. Leave one blank line between the last paragraph and the first tag. See `review-tags.md` for the complete tag reference.

```
Fixes: 1a2b3c4d5e6f ("tcp: add CWR state machine")
Cc: stable@vger.kernel.org
Reported-by: Alice Developer <alice@example.com>
Signed-off-by: Your Name <your@email.com>
```

---

## The `---` Separator

Text placed after a `---` line in a patch is not included in the commit message when the patch is applied with `git am`. Use this section for:

- **Patch statistics**: `git format-patch` puts the diffstat here automatically.
- **Version changelog**: For v2+, add `Changes in vN:` here so reviewers can see what changed without it cluttering the permanent commit history.
- **Additional context**: Notes for reviewers that are not appropriate in the permanent commit message.

Example of content after `---`:

```
---
Changes in v3:
- Use READ_ONCE() instead of plain dereference (Eric Dumazet)
- Add comment explaining why CWR halves RTO (Jakub Kicinski)

Changes in v2:
- Fix typo in commit message
- Add missing blank line before Fixes: tag

 net/ipv4/tcp_timer.c | 14 ++++++++++----
 1 file changed, 10 insertions(+), 4 deletions(-)
```

---

## Adding Tags to Commit Messages

### Fixes Tag

When fixing a regression or bug introduced by a specific commit, add a `Fixes:` tag. This is important: it tells automated tools which stable trees need the fix and helps maintainers understand the history.

Generate the correct format with:

```bash
git log --format="Fixes: %h (\"%s\")" -1 <bad-commit-sha>
```

This produces output like:

```
Fixes: 1a2b3c4d5e6f ("tcp: add CWR state machine")
```

The abbreviated SHA must be at least 12 characters. Do not manually shorten it.

### Stable Backport Request

To request that your fix be backported to stable/LTS kernel trees, add:

```
Cc: stable@vger.kernel.org
```

To target a specific minimum version:

```
Cc: stable@vger.kernel.org # 5.15+
```

This tag is usually paired with a `Fixes:` tag. The stable team will review whether the fix is appropriate for backport.

### Signed-off-by (Required)

Every patch you submit **must** include your `Signed-off-by:` line. This certifies under the Developer Certificate of Origin (DCO) that you have the right to submit this code under the kernel's license.

```
Signed-off-by: Your Name <your@email.com>
```

Use the exact name and email from your git config:

```bash
git config user.name
git config user.email
```

---

## Sending Patches with git send-email

### Basic Usage

```bash
# Send a single patch to a maintainer and CC the mailing list
git send-email \
  --to maintainer@example.com \
  --cc subsystem-list@vger.kernel.org \
  0001-my-fix.patch

# Send an entire series (cover letter + patches)
# git send-email threads them correctly automatically
git send-email \
  --to maintainer@example.com \
  --cc subsystem-list@vger.kernel.org \
  *.patch

# Use get_maintainer.pl output directly
git send-email \
  --cc-cmd="./scripts/get_maintainer.pl --norolestats 0001-my-fix.patch" \
  0001-my-fix.patch
```

### git send-email Configuration

Add to `~/.gitconfig`:

```ini
[sendemail]
    smtpServer = smtp.example.com
    smtpServerPort = 587
    smtpEncryption = tls
    smtpUser = you@example.com
    # Prompt for password each time (safer than storing it)
    smtpAuth = PLAIN

    # Confirm before sending each email
    confirm = always

    # Do not CC yourself automatically
    suppresscc = self

    # Suppress the "Please review..." prompt
    suppressfrom = false
```

For Gmail, use an app-specific password and `smtp.gmail.com:587`. Many kernel developers use `msmtp` or `postfix` as the SMTP backend.

### Dry Run Before Sending

Always do a dry run first to verify threading and recipients:

```bash
git send-email --dry-run --to maintainer@example.com *.patch
```

---

## Revision Workflow

When you receive review feedback and need to resubmit:

1. **Make your changes** on the same branch (amend commits or add fixup commits and rebase).

2. **Regenerate with the new version number**:
   ```bash
   git format-patch -3 HEAD --cover-letter -v2
   ```

3. **Update the cover letter**:
   - Update the subject to reflect the series state
   - Add `Changes in v2:` section listing what changed, referencing the reviewers whose comments prompted each change

4. **Add changelog to individual patches** (after `---`) if the changes to that specific patch are significant enough to warrant explanation.

5. **Send as a new thread**: Do NOT reply to the old v1 thread. Send v2 as a fresh email. Some maintainers prefer you add `In-Reply-To:` header pointing to the v1 cover letter — check subsystem norms, but when in doubt, send fresh.

6. **Mark old series as superseded** on patchwork (if you have access).

Example changelog in cover letter for v2:

```
Changes in v2:
- Use rcu_read_lock() instead of local_bh_disable() (Eric Dumazet)
- Split patch 2 into two logical changes (Jakub Kicinski)
- Fix potential NULL dereference on error path (patch 3, found by kernel test robot)
- Add missing Fixes: tag on patch 1
```

Keep changelogs concise but attribute feedback to the reviewer. This shows you read the review and lets reviewers quickly verify their comments were addressed.
