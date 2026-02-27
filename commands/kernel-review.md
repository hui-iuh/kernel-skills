# /kernel-review

Review open kernel or BPF code for correctness, style, locking, and safety.

## Usage

```
/kernel-review
```

Invoke with no arguments. Claude will review all open kernel C files.

## What This Command Does

Reviews all open `.c`, `.h`, and `.bpf.c` files and produces a structured code review covering:

1. **Correctness** — logic errors, off-by-one, wrong API usage
2. **Locking** — missing locks, wrong lock type, potential deadlocks, ABBA ordering
3. **Memory** — leaks, use-after-free, wrong GFP flags, stack overflow potential
4. **Error handling** — unchecked return values, missing cleanup on error paths
5. **Style** — kernel coding style violations (CodingStyle), checkpatch issues
6. **Safety** — integer overflow, userspace pointer handling, NULL dereferences
7. **BPF-specific** (if reviewing BPF code) — verifier issues, CO-RE correctness, version compatibility

## Instructions for Claude

When the user invokes `/kernel-review`:

1. **Read all open kernel/BPF files**

2. **Identify the file type**:
   - `.bpf.c` → BPF program review (verifier rules, CO-RE, map usage)
   - `.c` / `.h` → Kernel module/subsystem review (locking, memory, style)

3. **For each issue found**, provide:
   - **Severity**: Critical / High / Medium / Low / Style
   - **Location**: `filename.c:line_number`
   - **Issue**: What's wrong
   - **Why**: Why it matters (potential bug, crash, security issue, etc.)
   - **Fix**: Specific code change to fix it

4. **Severity guidelines**:
   - **Critical**: Crash, corruption, security vulnerability (buffer overflow, use-after-free)
   - **High**: Logic error that causes incorrect behavior, deadlock potential, memory leak
   - **Medium**: Wrong API usage, missing error check that could cause issues
   - **Low**: Suboptimal but works, potential performance issue
   - **Style**: checkpatch violation, naming convention, comment style

5. **Kernel-specific checks**:

   **Locking:**
   - Are all shared data structures protected by a lock?
   - Is `GFP_ATOMIC` used when a spinlock is held?
   - Could this deadlock with another lock in the system?
   - Is `spin_lock_irqsave` needed (is this lock acquired from IRQ handlers)?

   **Memory:**
   - Are all allocations checked for NULL before use?
   - Are all allocations freed on all error paths?
   - Is `krealloc` result stored (never do `ptr = krealloc(ptr, ...)` — leaks on failure)?
   - Is `copy_from_user`/`copy_to_user` used for userspace data?

   **BPF-specific:**
   - Are all `bpf_map_lookup_elem()` results null-checked?
   - Are loops bounded?
   - Does stack usage stay under 512 bytes?
   - Is `BPF_CORE_READ` used for kernel struct fields?
   - Is the program type correct for the intended hook?

   **Style:**
   - Follows `Documentation/process/coding-style.rst`?
   - Functions under 80 columns (soft limit), no tabs-as-spaces
   - Comments explain WHY, not WHAT
   - No trailing whitespace

## Output Format

```markdown
## Code Review: `filename.c`

### Summary

- **Critical**: X issues
- **High**: Y issues
- **Medium**: Z issues
- **Style**: W issues

---

### Issue 1 — [Critical/High/Medium/Low/Style]

**Location:** `filename.c:42` — `function_name()`

**Issue:** Missing null check after `bpf_map_lookup_elem()`.

**Why:** If the map doesn't contain the key, `val` will be NULL. Dereferencing it at line 43 will be rejected by the BPF verifier (or crash the kernel in module code).

**Fix:**
```c
// Before:
u64 *val = bpf_map_lookup_elem(&my_map, &key);
*val += 1;  // ← BUG

// After:
u64 *val = bpf_map_lookup_elem(&my_map, &key);
if (!val)
    return 0;
*val += 1;  // ← safe
```

---

[repeat for each issue]

### Overall Assessment

[Summary: is this code ready to submit? What are the most important things to fix?]
```
