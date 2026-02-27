# /ebpf-debug

Analyze and fix BPF verifier errors in open files.

## Usage

```
/ebpf-debug
```

Invoke with no arguments. Claude will read all open `.bpf.c` files and any pasted verifier error output.

## What This Command Does

1. Reads all open BPF-related files (`.bpf.c`, `.bpf.h`)
2. Looks for verifier error output in the conversation
3. Identifies the specific verifier constraint being violated
4. Explains WHY the verifier rejects it (not just that it's rejected)
5. Provides a minimal, targeted fix
6. Explains how to avoid the issue in future code

## Instructions for Claude

When the user invokes `/ebpf-debug`:

1. **Read all open `.bpf.c` files** in the current context

2. **Look for verifier error output** — it may be:
   - Pasted directly in the conversation
   - From `bpftool prog load ... 2>&1`
   - From libbpf's stderr output
   - From `dmesg` after failed load

3. **Identify the verifier error category**:
   - `type=map_value_or_null` → missing null check after map lookup
   - `back-edge` or `too large` → unbounded or excessive loop
   - `invalid mem access` or `out-of-bounds` → missing bounds check
   - `Looks like the BPF stack limit` → stack overflow (>512B)
   - `R0 !read_ok` → not all code paths return a value
   - `invalid bpf_context access` → accessing wrong context field
   - `cannot pass map_type X into func Y` → wrong map type for helper
   - `kernel doesn't support` → feature not available in kernel version

4. **Find the exact line** in the BPF source that causes the issue

5. **Explain the verifier's reasoning** — the verifier is tracking register types and value ranges. Explain what state the verifier has at the failing instruction and why it can't prove safety.

6. **Provide a fix** that is:
   - Minimal (change only what's needed)
   - Correct (actually fixes the verifier concern)
   - Explained (why this fix satisfies the verifier)

7. **Check for related issues** — often fixing one error reveals the next. Mention likely follow-on issues.

## Common Error Patterns and Fixes

### Pattern 1: Missing null check
```
R1 type=map_value_or_null expected=map_value
```
Fix: Add `if (!val) return 0;` after map lookup.

### Pattern 2: Unbounded loop
```
back-edge from insn X to Y
```
Fix: Add explicit bound to loop variable or use `bpf_loop()`.

### Pattern 3: Stack overflow
```
Looks like the BPF stack limit of 512 bytes is exceeded
```
Fix: Move large local variables to a per-CPU array map.

### Pattern 4: Packet bounds
```
invalid access to packet, off=X size=Y, R2(id=0,off=X,r=Y) is beyond packet limit
```
Fix: Add bounds check: `if ((void *)(ptr + 1) > data_end) return XDP_PASS;`

### Pattern 5: Wrong context field access
```
invalid bpf_context access off=X size=Y
```
Fix: Check the allowed fields for this program type.

## Output Format

```markdown
## BPF Verifier Error Analysis

**Error:** `[paste of error message]`

**Location:** `filename.bpf.c:line_number` — `function_name()`

**Root Cause:** [Precise explanation of what the verifier cannot prove]

**The verifier's reasoning:**
[Walk through register state at the failing instruction]

### Fix

```c
// Before (causing error)
[problematic code]

// After (verifier accepts)
[fixed code]
```

**Why this works:** [Explain how the fix satisfies the verifier's requirements]

**Watch out for:** [Related issues to check]
```
