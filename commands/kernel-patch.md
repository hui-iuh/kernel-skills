# /kernel-patch

Prepare a patch or patch series for LKML submission.

## Usage

```
/kernel-patch
```

Invoke with no arguments. Claude will analyze open files and git state to prepare a submission-ready patch series.

## What This Command Does

1. Reviews the changes to be submitted (from git diff or open files)
2. Checks commit message format and content
3. Runs through the submission checklist (checkpatch, maintainers, tags)
4. Helps write or improve the cover letter
5. Determines the correct mailing list and git tree
6. Generates the `git format-patch` and `git send-email` commands

## Instructions for Claude

When the user invokes `/kernel-patch`:

### Step 1: Understand the Changes

Ask or determine:
- What subsystem do the changes affect? (net, mm, bpf, fs, etc.)
- Is this a bug fix or new feature?
- Which kernel tree/branch should it target? (fixes vs -next)
- Has this been submitted before? (v2, v3?)

### Step 2: Analyze Commit Messages

For each commit in the series, check:

**Subject line:**
- Format: `subsystem: component: short description` (under 72 chars)
- No period at end
- Imperative mood ("fix foo", not "fixes foo" or "fixed foo")
- Accurate (describes what the patch actually does)

**Body:**
- First paragraph: what problem exists
- Second paragraph: what this patch does and why
- No "this patch does X" — just say what it does
- Testing information

**Tag block:**
- `Signed-off-by:` present and correct
- `Fixes: <sha> ("subject")` if applicable (use full format)
- `Cc: stable@vger.kernel.org` if it's a fix that should backport

### Step 3: Run the Checklist

```bash
# 1. Identify maintainers (ALWAYS do this)
./scripts/get_maintainer.pl path/to/changed/file

# 2. Run checkpatch
./scripts/checkpatch.pl --strict path/to/patch.patch

# 3. Build test (at minimum)
make -C . M=drivers/my/module

# 4. Verify applies to correct base
git log --oneline -5 <maintainer-tree>/master
```

### Step 4: Generate Format Commands

Provide the exact `git format-patch` command:
```bash
# Single patch
git format-patch -1 HEAD --subject-prefix="PATCH net-next"

# Series with cover letter
git format-patch -3 HEAD --cover-letter --subject-prefix="PATCH bpf-next"

# Version 2
git format-patch -3 HEAD --cover-letter -v2 --subject-prefix="PATCH bpf-next v2"
```

### Step 5: Generate Send Command

```bash
git send-email \
    --to maintainer@email.com \
    --cc list@vger.kernel.org \
    --cc stable@vger.kernel.org \  # if applicable
    *.patch
```

### Step 6: Cover Letter Content

If there's a series, help write the cover letter:
- Subject: `[PATCH <prefix> v2 0/N] Series title`
- Body structure:
  1. Problem description (2-3 sentences)
  2. Approach taken (1-2 sentences)
  3. Testing done (what was tested, how)
  4. Changes from previous version (for v2+)

## Output Format

```markdown
## Patch Submission Checklist

### Commit: "subsystem: fix the thing"

**Subject:** ✅ Good format / ⚠️ Issue: [description]

**Body:**
- ✅ Problem description present
- ⚠️ Missing: what testing was done
- ❌ "This patch does X" — rewrite to just "Do X because Y"

**Tags:**
- ✅ Signed-off-by present
- ⚠️ Missing: Fixes: tag (this appears to fix a regression)
- ❌ Missing: Cc: stable@vger.kernel.org

### Suggested Fixes

**Improved commit message:**
```
net: tcp: fix retransmit timer not resetting on CWR

When congestion is triggered by ECN, the retransmit timer may not
reset correctly because tcp_cwnd_reduction() clears the CWR flag
before tcp_xmit_retransmit_queue() checks it.

Fix this by checking the CWR flag before calling
tcp_cwnd_reduction() in the timeout handler.

Fixes: abc123def456 ("tcp: add ECN support to retransmit timer")
Cc: stable@vger.kernel.org
Signed-off-by: Your Name <email>
```

### Submission Commands

```bash
# Find maintainers
./scripts/get_maintainer.pl net/ipv4/tcp_timer.c

# Check patch
./scripts/checkpatch.pl --strict 0001-net-tcp-fix-retransmit.patch

# Format
git format-patch -1 HEAD --subject-prefix="PATCH net"

# Send
git send-email \
    --to davem@davemloft.net \
    --to kuba@kernel.org \
    --cc netdev@vger.kernel.org \
    --cc stable@vger.kernel.org \
    0001-net-tcp-fix-retransmit.patch
```

### Target Tree

**Subsystem:** networking
**Tree:** `net` (bug fix) — NOT `net-next` (fixes go to the stable tree)
**Why:** This is a bug fix for existing behavior, not a new feature.
```
