# /kernel-experiment

Plan and run a kernel tracing experiment.

## Usage

```
/kernel-experiment <what to measure or investigate>
```

## Examples

```
/kernel-experiment measure tcp retransmit latency per connection
/kernel-experiment find which processes are writing to disk most
/kernel-experiment trace page fault frequency by process
/kernel-experiment measure scheduler wakeup latency
/kernel-experiment find what's causing high system CPU usage
/kernel-experiment trace memory allocation failures (ENOMEM)
```

## What This Command Does

1. Asks clarifying questions if needed (kernel version, environment, access level)
2. Selects the right tool for the question (bpftrace, ftrace, perf, BPF program)
3. Provides ready-to-run commands or scripts
4. Explains how to interpret the output
5. Suggests follow-up experiments if the initial data raises more questions

## Instructions for Claude

When the user invokes `/kernel-experiment <what>`:

### Step 1: Choose the Right Tool

```
What to measure?
├── Quick answer, one-liner OK?
│   └── YES → bpftrace one-liner
├── Need aggregation, histograms, maps?
│   └── YES → bpftrace script or BPF program
├── Hardware counters (CPU cycles, cache misses)?
│   └── YES → perf stat / perf record
├── Function call tracing with timing?
│   └── YES → ftrace function_graph or trace-cmd
├── System-wide CPU flamegraph?
│   └── YES → perf record -g + FlameGraph
└── Scheduled event at fixed rate?
    └── YES → bpftrace interval probe or perf record -F 99
```

### Step 2: Tool Selection Rationale

Explain briefly WHY you chose this tool over alternatives.

### Step 3: Provide Ready-to-Run Commands

Format: shell commands the user can copy-paste directly.

For **bpftrace**:
```bash
# Explain what each part does inline
bpftrace -e '
kprobe:tcp_retransmit_skb {
    @[comm, pid] = count();
}
END {
    print(@);
}'
```

For **ftrace** (when bpftrace unavailable):
```bash
cd /sys/kernel/tracing
echo function_graph > current_tracer
echo tcp_retransmit_skb > set_graph_function
echo 1 > tracing_on
sleep 5
echo 0 > tracing_on
cat trace | head -50
echo nop > current_tracer
```

For **perf**:
```bash
# Record 30 seconds with call graphs
perf record -F 99 -g -a sleep 30
perf report --stdio | head -100
```

### Step 4: Interpret the Output

Tell the user:
- What numbers to look for
- What "normal" looks like vs "abnormal"
- How to read histograms, stacks, or counts

### Step 5: Suggest Follow-up

Based on the initial experiment, what would be the next question to investigate?

## Output Format

```markdown
## Experiment: <what to measure>

**Tool:** bpftrace / ftrace / perf / BPF program
**Why this tool:** [brief rationale]

**Requirements:**
- Kernel: >= X.Y
- Root access or CAP_BPF+CAP_PERFMON
- [tool] installed

### Run

```bash
[ready-to-run command]
```

### What You'll See

[Example output and how to interpret it]

### Interpreting Results

- If X is high → means Y
- Normal range: ...
- Warning signs: ...

### Follow-up Questions

If the results show high retransmits, next investigate:
```bash
[follow-up command]
```
```
