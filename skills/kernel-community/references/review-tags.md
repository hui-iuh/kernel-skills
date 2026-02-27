# Review Tags Reference

Tags are structured trailer lines at the bottom of a commit message. They record authorship, review status, provenance, and other metadata. Kernel tooling (patchwork, stable scripts, etc.) parses these mechanically, so correct formatting matters.

Tags appear between the last paragraph of the commit message body and the end of the message, separated by a blank line. The conventional ordering is described at the end of this file.

---

## Required Tag

### `Signed-off-by: Name <email>`

**Required on every patch without exception.**

The `Signed-off-by:` tag is the Developer Certificate of Origin (DCO). By adding it, you certify (under https://developercertificate.org/) that:

- You wrote the code, OR
- You have the right to submit it under the open source license used, AND
- You understand that your contribution is public and may be incorporated into the kernel

A patch without a `Signed-off-by:` from its author will not be accepted by any kernel maintainer.

Your `Signed-off-by:` must use your real name (no pseudonyms) and match your git author identity:

```
Signed-off-by: Alice Developer <alice@example.com>
```

Add it automatically:

```bash
git commit --signoff
# or the short form:
git commit -s
```

When a maintainer applies your patch to their tree, they often add their own `Signed-off-by:` as well, indicating the patch passed through their hands. Multiple `Signed-off-by:` lines are normal and expected — they form a chain of custody.

---

## Attribution Tags

### `Reported-by: Name <email>`

Add when the patch fixes a bug that was reported by someone else. Gives credit to the reporter and helps track the bug lifecycle.

```
Reported-by: Bob Tester <bob@example.com>
```

If the reporter used a bug tracker, pair with a `Closes:` or `Link:` tag. You do not need the reporter's permission to add `Reported-by:`, but it is courteous to let them know.

### `Suggested-by: Name <email>`

Add when someone suggested the implementation approach you used, but did not write the code themselves.

```
Suggested-by: Charlie Reviewer <charlie@example.com>
```

### `Co-developed-by: Name <email>`

When two or more people jointly wrote the patch, list each co-author with `Co-developed-by:`. This tag **must** be immediately followed by a `Signed-off-by:` from the same person, certifying their DCO agreement.

```
Co-developed-by: Diana Engineer <diana@example.com>
Signed-off-by: Diana Engineer <diana@example.com>
Signed-off-by: Alice Developer <alice@example.com>
```

The final `Signed-off-by:` should be from the person submitting the patch (the author in git terms).

---

## Review and Approval Tags

### `Reviewed-by: Name <email>`

A reviewer has read the patch, checked it for correctness, and is satisfied with it. This is the strongest positive signal short of the maintainer applying the patch.

Key points:
- The author can add `Reviewed-by:` to subsequent versions of the same patch without asking the reviewer again — the review of v1 carries forward if the changes are minor and don't affect the reviewed code
- If v2 significantly changes the reviewed code, the reviewer should re-review before their tag is re-added
- Maintainers take `Reviewed-by:` seriously; a patch with multiple `Reviewed-by:` tags from trusted reviewers is likely to be applied quickly

```
Reviewed-by: Eric Reviewer <eric@example.com>
```

### `Acked-by: Name <email>`

A maintainer or subject-matter expert is OK with the patch being applied, but is not vouching for detailed code correctness to the same degree as `Reviewed-by:`. Common scenarios:

- A subsystem maintainer acks a change to their code that is going through a different tree (e.g., a netdev maintainer acks a networking change going through the BPF tree)
- An expert in a related area confirms the approach is sound without having done a line-by-line review

```
Acked-by: Jakub Kicinski <kuba@kernel.org>
```

`Acked-by:` is weaker than `Reviewed-by:` but still valuable signal for maintainers.

### `Tested-by: Name <email>`

Someone ran the patch (or patch series) on real hardware or in a real environment and it worked correctly. The author can add this tag after receiving an email from the tester stating that their test passed.

```
Tested-by: Frank Tester <frank@example.com>
```

Include the tested-by in subsequent revisions of the patch if the tested code has not changed significantly.

---

## Provenance and Tracking Tags

### `Fixes: <sha12> ("commit subject")`

Links this patch to the commit that introduced the bug being fixed. The SHA must be at least 12 hex characters.

**Why it matters**:
- Stable tree scripts use `Fixes:` to automatically identify which stable branches need the fix
- It helps reviewers understand the context
- It creates a searchable audit trail in git log

Generate the correct format automatically:

```bash
git log --format="Fixes: %h (\"%s\")" -1 <bad-commit-sha>
```

Example output:
```
Fixes: 1a2b3c4d5e6f ("tcp: add CWR congestion window reduction")
```

The commit subject must be quoted with straight double quotes exactly as shown. Do not paraphrase or shorten it.

### `Cc: stable@vger.kernel.org`

Requests that the stable team consider backporting this fix to stable/LTS kernel releases. This tag is processed mechanically by stable tree scripts.

```
Cc: stable@vger.kernel.org
```

To specify a minimum kernel version for the backport:

```
Cc: stable@vger.kernel.org # 5.15+
Cc: stable@vger.kernel.org # 6.1+
```

Without a version qualifier, the stable team will determine which releases are applicable based on the `Fixes:` tag. Always pair `Cc: stable@vger.kernel.org` with a `Fixes:` tag when possible.

### `Link: https://lore.kernel.org/...`

Links to a relevant discussion thread, bug report, or related patch on lore.kernel.org or another URL. Use this to connect the commit to context that is not in the commit message itself.

```
Link: https://lore.kernel.org/bpf/20240114153042.12345-1-alice@example.com/
```

Some maintainers add a `Link:` tag pointing to the patch submission thread when they apply a patch, creating a permanent record of the review discussion.

### `Closes: https://...`

Similar to `Link:`, but specifically for issues or bug reports that this patch closes. Some issue trackers (GitHub, GitLab) process `Closes:` automatically to close the issue when the commit is merged.

```
Closes: https://bugzilla.kernel.org/show_bug.cgi?id=12345
```

---

## Tag Ordering Convention

When multiple tags are present, use this ordering. Not every tag will be present in every commit; include only those that apply.

```
Reported-by: Name <email>          # Who found the bug
Closes: https://...                # Issue being closed
Fixes: <sha12> ("commit subject")  # Commit that introduced the bug
Cc: stable@vger.kernel.org         # Stable backport request (with version if needed)
Link: https://lore.kernel.org/...  # Reference to discussion
Suggested-by: Name <email>         # Who suggested the approach
Co-developed-by: Name <email>      # Co-author (if any)
Signed-off-by: Co-author <email>   # Co-author's DCO (immediately after Co-developed-by)
Signed-off-by: Your Name <email>   # Your DCO — always last of the S-o-b chain
Reviewed-by: Name <email>          # Reviewers (added after review received)
Acked-by: Name <email>             # Acks (added after ack received)
Tested-by: Name <email>            # Testers (added after test confirmation received)
```

Tags that are added by the patch author go above `Signed-off-by:`. Tags received from others (review tags) typically go after the author's `Signed-off-by:`.

---

## Practical Examples

### Bug fix with stable backport

```
net/ipv6: fix use-after-free in ip6_dst_ifdown

When ip6_dst_ifdown() is called concurrently with dst_release(),
the dst refcount can reach zero while ip6_dst_ifdown() still holds
a pointer to the dst, leading to a use-after-free.

Hold a reference across the critical section to prevent this.

Fixes: 3f1ea2d4a0b2 ("ipv6: rework dst GC logic")
Cc: stable@vger.kernel.org
Reported-by: syzbot+abc123@syzkaller.appspotmail.com
Link: https://lore.kernel.org/netdev/000000001234567890@google.com/
Signed-off-by: Alice Developer <alice@example.com>
```

### New feature patch

```
bpf: add bpf_get_ns_current_pid_tgid() helper

BPF programs running in network namespaces need a way to get the
pid/tgid relative to the current network namespace rather than
the init namespace. The existing bpf_get_current_pid_tgid() always
returns the init namespace values.

Add a new bpf_get_ns_current_pid_tgid() helper that takes a device
and inode number identifying the target namespace and returns the
pid/tgid as seen from that namespace.

Tested with the included selftest on x86_64.

Suggested-by: Daniel Borkmann <daniel@iogearbox.net>
Signed-off-by: Alice Developer <alice@example.com>
Reviewed-by: Andrii Nakryiko <andrii@kernel.org>
```

### Patch from multiple co-authors

```
mm/slub: reduce lock contention in kmem_cache_alloc

The per-cpu freelist lock in slub is a bottleneck on high-core-count
systems. Replace the spinlock with an atomic operation for the common
path where the freelist is non-empty.

This was developed jointly based on profiling data collected during
the 2024 kernel summit memory management session.

Co-developed-by: Bob Engineer <bob@example.com>
Signed-off-by: Bob Engineer <bob@example.com>
Co-developed-by: Carol Developer <carol@example.com>
Signed-off-by: Carol Developer <carol@example.com>
Signed-off-by: Alice Developer <alice@example.com>
Reviewed-by: Vlastimil Babka <vbabka@suse.cz>
Tested-by: Dave Tester <dave@example.com>
```
