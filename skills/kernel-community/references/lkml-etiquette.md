# LKML Email Etiquette

## Plain Text Email: Non-Negotiable

The Linux kernel mailing list infrastructure does not support HTML email. Many mailing list subscribers use terminal-based mail clients that cannot render HTML. Sending HTML email will:

- Cause your patches to be rejected by the mailing list software
- Make you appear uninformed to maintainers
- Often result in your email being ignored entirely

**You must configure your mail client to send plain text only.** This is not optional.

---

## Mail Clients That Work

### mutt / neomutt

The most common choice among kernel developers. Native plain text, excellent patch handling, scriptable.

```bash
# ~/.muttrc relevant settings
set send_charset="us-ascii:utf-8"
set text_flowed=no
# Use your MTA (sendmail/msmtp) or SMTP:
set smtp_url="smtp://you@smtp.example.com:587/"
```

### Thunderbird

Thunderbird can be configured for plain text but requires attention:

- **Account Settings → Composition & Addressing**: Uncheck "Compose messages in HTML format"
- Install the **"Toggle HTML" add-on** for per-message control
- In Preferences → General → Config Editor: set `mailnews.send_plaintext_flowed` to `false`
- Verify with a test email that no HTML is included in the raw source

### aerc

A modern terminal email client designed with patch workflows in mind. Supports `git send-email`-style workflows natively. Plain text by default.

### notmuch + Emacs (notmuch-emacs)

Popular among developers who use Emacs. The `message-mode` in Emacs handles plain text correctly. Combine with `msmtp` or `sendmail` for sending.

### What NOT to Use

- **Gmail web interface**: Tends to add HTML and rewrap lines, breaking patch formatting. If you must use Gmail, use it via IMAP with a proper client.
- **Outlook**: Notorious for converting plain text to HTML and mangling whitespace.
- **Apple Mail**: Can add HTML parts even when configured for plain text.

---

## Reply Style: Inline (Interleaved) Quoting

LKML uses inline (interleaved) quoting, sometimes called "bottom posting per point." The rules are:

### DO

- Quote the specific section you are responding to
- Place your reply **immediately below** the quoted text it addresses
- Delete quoted text that is not relevant to your reply
- Delete quoted signatures entirely
- Repeat this pattern for multiple points in the same email

### DO NOT

- Top-post (reply above all quoted text)
- Quote the entire previous message without trimming
- Leave quoted footers, disclaimers, or signatures
- Reply with only "Fixed." without quoting what was fixed

### Example of Correct Inline Reply

Original message contained:

```
> The locking here looks wrong. You need to hold the RCU read lock
> before dereferencing the pointer in line 47.
>
> Also, the function name should follow the existing convention,
> consider renaming to tcp_cwnd_reduce_on_cwr().
```

Correct reply:

```
On Tue, Jan 14 2025, Eric Dumazet wrote:
> The locking here looks wrong. You need to hold the RCU read lock
> before dereferencing the pointer in line 47.

Good catch. I'll wrap lines 47-52 in rcu_read_lock()/rcu_read_unlock().
Will fix in v2.

> Also, the function name should follow the existing convention,
> consider renaming to tcp_cwnd_reduce_on_cwr().

Agreed, I'll rename it. The v2 will use tcp_cwnd_reduce_on_cwr()
throughout.
```

---

## Fetching Patches from lore for Testing

When a patch appears on the mailing list and you want to test it locally:

### Using the b4 Tool (Recommended)

`b4` is the modern way to interact with kernel patches via lore.kernel.org:

```bash
# Install b4
pip install b4
# or: pip3 install b4

# Apply a patch series by message-id
# The message-id is the last part of the lore.kernel.org URL
b4 am 20240114153042.12345-1-author@example.com

# b4 will fetch the whole series, reconstruct threading,
# and produce an mbox file ready for git am

# To apply directly:
b4 am -o - 20240114153042.12345-1-author@example.com | git am
```

### Finding the Message-ID

The message-id is embedded in the lore.kernel.org URL:

```
https://lore.kernel.org/bpf/20240114153042.12345-1-author@example.com/
                                ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^
                                This is the message-id
```

You can also find the message-id in the email headers (`Message-ID:` field).

### Using git am Directly

```bash
# Download the raw mbox from lore (click "raw" or "mbox" link)
# Then apply:
git am < downloaded-patch.mbox

# Apply while keeping whitespace errors (sometimes needed for old patches)
git am --whitespace=nowarn < patch.mbox
```

---

## Responding to Review

Responding well to review is as important as writing good patches. Maintainers remember who handles feedback gracefully.

### Address Every Comment

Read every comment in the review thread. For each comment:

1. If you agree and will fix it: say so and describe the fix
2. If you agree partially: explain what you'll change and why you're not doing the rest
3. If you disagree: explain your reasoning clearly and respectfully. Provide technical justification.

Do not silently ignore comments. If a comment is unclear, ask for clarification.

### Format for a Review Response

```
On Wed, Jan 15 2025, Jakub Kicinski wrote:
> Patch 2/3 looks good overall, but I have a couple of nits:
>
> > +       if (sk->sk_state == TCP_CLOSE)
> > +               return -EINVAL;
>
> This check already exists in tcp_sendmsg(). Is it necessary here too?

You're right that tcp_sendmsg() checks this, but tcp_sendpage() takes
a different path and skips tcp_sendmsg(). I'll add a comment explaining
why the duplicate check is needed to prevent future cleanup from removing
it thinking it's redundant.

> > +       cwnd >>= 1;
>
> Should use max(cwnd >> 1, TCP_INIT_CWND) to avoid going below the
> minimum window size.

Good point. I'll add the max() guard in v2.
```

### Preparing the Next Version

After addressing all review comments:

1. Amend the relevant commits (`git rebase -i` + `git commit --amend`)
2. Run `checkpatch.pl` again
3. Run relevant tests again
4. Generate v2 with `git format-patch --reroll-count=2 --cover-letter`
5. Update the cover letter with `Changes in v2:` section
6. Send v2 as a **new thread** (do not reply to the v1 thread in most subsystems)

---

## The b4 Tool — Extended Reference

`b4` automates common kernel development workflows:

### Applying Patches

```bash
# Fetch and apply a patch series from lore
b4 am <message-id>

# Preview what will be applied without applying
b4 am --preview <message-id>

# Apply to a specific branch
b4 am -b my-test-branch <message-id>

# Fetch as mbox only (don't apply)
b4 am -o patches/ <message-id>
```

### Preparing and Sending Patches

```bash
# Initialize a new patch series in the current branch
b4 prep --new feature-branch

# Show the series that would be sent
b4 prep --show-revision

# Send the series (reads To/Cc from cover letter trailers)
b4 send

# Dry run — show what would be sent without sending
b4 send --dry-run

# Send v2, automatically adding changelog from prep notes
b4 send --revision 2
```

### Finding and Following Threads

```bash
# Search for patches by author or subject on lore
b4 search --author alice@example.com --project bpf

# Get the thread for a specific message
b4 ty <message-id>   # generate a thank-you message with all review tags
```

---

## Timing and Patience

The kernel development community operates on volunteer time. Keep these norms in mind:

- **Response within a week** is generally considered polite. Do not send follow-up "ping" emails within 48 hours of your initial submission.
- **Ping after two weeks** if you've received no feedback. Keep the ping brief: "Gentle ping on this series — any feedback?" Reply to the cover letter thread.
- **During the merge window** (first two weeks after a release), maintainers are busy with pull requests. Do not expect quick reviews during this period.
- **During -rc cycles**, maintainers are focused on fixes. New features may wait until after the release.
- **Subsystem-specific submission windows**: Some subsystems (like netdev) close to new features for a period around the merge window. Check the subsystem mailing list for announcements.

---

## Finding Message IDs and Thread Permalinks

Each email on lore.kernel.org has a stable permalink. To find the message-id for a given email:

1. **From the lore URL**: The message-id is the path component after the list name.
   `https://lore.kernel.org/netdev/20240114153042.12345-1-alice@example.com/`
   Message-id: `20240114153042.12345-1-alice@example.com`

2. **From email headers**: Open the raw email source and look for the `Message-ID:` header.

3. **From patchwork**: Each patch entry on patchwork.kernel.org links back to the lore thread.

The message-id of the **cover letter** (or first patch in a single-patch series) is the canonical identifier for the series. Use this when referencing the series in follow-up emails or with `b4 am`.
