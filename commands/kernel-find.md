# /kernel-find

Look up a kernel symbol, function, or data structure.

## Usage

```
/kernel-find <symbol>
```

## Examples

```
/kernel-find vfs_read
/kernel-find task_struct
/kernel-find tcp_sendmsg
/kernel-find bpf_map_lookup_elem
/kernel-find schedule
```

## What This Command Does

1. Looks up the symbol on Elixir Cross Reference (elixir.bootlin.com)
2. Summarizes where it's defined, declared, and used
3. Explains what it does in the context of the kernel
4. Lists the key callers and callees
5. Notes any version-specific changes

## Instructions for Claude

When the user invokes `/kernel-find <symbol>`:

1. **Look up the symbol on Elixir Cross Reference**:
   - URL format: `https://elixir.bootlin.com/linux/latest/ident/<symbol>`
   - Fetch the page and parse the results

2. **Identify the definition**:
   - Where is it defined? (file path, line number)
   - What type is it? (function, struct, macro, enum, typedef)

3. **Explain what it does**:
   - Function: signature, parameters, return value, what it does
   - Struct: key fields and their purpose
   - Macro: what it expands to and when to use it

4. **Show key callers** (up to 5):
   - Which subsystems use this?
   - Any usage patterns to note?

5. **Show key callees** (for functions, up to 5):
   - What does it call internally?
   - What locks does it acquire?

6. **Note version history**:
   - When was it introduced?
   - Has it changed significantly?
   - Any deprecation?

7. **Provide the Elixir link** for the user to explore further:
   ```
   https://elixir.bootlin.com/linux/latest/ident/<symbol>
   ```

## When Elixir is Unavailable

If the fetch fails, provide information from training data. Note that this may not reflect the latest kernel version and suggest:
- `grep -r "symbol" /usr/src/linux/` (if kernel source is local)
- `cscope -R -f cscope.out` with the kernel source
- The Elixir URL for manual lookup

## Output Format

```markdown
## `symbol_name`

**Type:** function / struct / macro / enum
**Defined in:** `path/to/file.c:line_number` (or `include/linux/header.h`)
**Prototype / Declaration:**

```c
return_type function_name(params...);
```

### What It Does

[Clear explanation of purpose and behavior]

### Parameters

| Parameter | Type | Description |
|---|---|---|
| param1 | type | description |

### Return Value

[What it returns, what errors it can return]

### Calling Context

[Which contexts this can be called from: process/interrupt/atomic]

### Key Callers

- `caller_function()` in `subsystem/file.c` — [why it calls this]

### Key Callees

- `called_function()` — [what it does]

### Version Notes

[Any version-specific information]

**Elixir:** https://elixir.bootlin.com/linux/latest/ident/symbol_name
```
