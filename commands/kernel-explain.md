# /kernel-explain

Explain a Linux kernel concept, function, or data structure in depth.

## Usage

```
/kernel-explain <concept or function name>
```

## Examples

```
/kernel-explain rcu_read_lock
/kernel-explain container_of
/kernel-explain GFP_ATOMIC
/kernel-explain task_struct->__state
/kernel-explain mmap_lock
```

## What This Command Does

When invoked, explain the given concept with:

1. **What it is** — one-sentence definition
2. **When to use it** — the exact context where this is appropriate
3. **How it works** — implementation detail, including data structures involved
4. **Code example** — minimal, correct, compilable example
5. **Version notes** — when was it introduced, when did it change, what changed
6. **Common mistakes** — what gets misused or confused about this
7. **Related concepts** — what to read next

## Instructions for Claude

When the user invokes `/kernel-explain <concept>`:

1. **Check the kernel version** — if the concept has API changes across versions, ask or state which version you're targeting. Default to LTS kernels (5.15, 6.1, 6.6).

2. **Use the kernel-internals, kernel-source-navigation, and ebpf-development skills** — pull in relevant information from those skills.

3. **Be precise** — do not be vague. "It's a synchronization primitive" is not useful. "It's an inline read-side lock that disables preemption on classic kernels, allowing safe access to RCU-protected pointers without the overhead of a spinlock" is useful.

4. **Show the full picture** — if explaining a locking primitive, explain what it protects, not just its API.

5. **Provide the actual kernel source location** — mention the header file where it's defined (e.g., `include/linux/rcupdate.h`).

6. **For functions**, explain:
   - Signature and parameters
   - Return value and error conditions
   - What context it can be called from (process/interrupt/atomic)
   - What it does internally (briefly)

7. **For data structures**, explain:
   - Key fields and their purpose
   - How it's allocated and freed
   - Locking convention for its fields
   - How it relates to other structures (the "object graph")

## Output Format

```markdown
## `concept_name` — Short Title

**Definition:** One precise sentence.

**Header:** `include/linux/example.h`

**Kernel version:** Introduced in X.Y, changed in A.B (renamed from old_name)

### When to Use

[When exactly you'd reach for this]

### How It Works

[Internal mechanism, data structures, algorithms]

### Code Example

```c
// Minimal correct example
```

### Version Notes

| Version | Change |
|---|---|
| X.Y | Introduced |
| A.B | Changed signature / renamed |

### Common Mistakes

- Mistake 1 and how to avoid it
- Mistake 2 and how to avoid it

### Related

- `related_concept_1` — why it's related
- `related_concept_2` — why it's related
```
