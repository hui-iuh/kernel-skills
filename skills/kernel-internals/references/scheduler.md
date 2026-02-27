# Linux Kernel Scheduler

## Scheduling Classes (Priority Order)

Linux uses multiple scheduling classes, tried in priority order:

1. **Stop class** — highest priority, CPU migration stopper
2. **Deadline class (SCHED_DEADLINE)** — real-time tasks with deadlines
3. **RT class (SCHED_FIFO, SCHED_RR)** — fixed-priority real-time
4. **CFS class (SCHED_NORMAL, SCHED_BATCH, SCHED_IDLE)** — default fair scheduler
5. **Idle class** — runs when nothing else wants the CPU

## CFS (Completely Fair Scheduler)

CFS attempts to give each task a fair share of CPU time. It uses a red-black tree ordered by "virtual runtime" (`vruntime`).

```
key concepts:
- vruntime: time task has run, normalized by weight (priority)
- Lower vruntime → scheduled next
- task with least vruntime is at leftmost node of rbtree
- On each tick, current task's vruntime increases
- When new task becomes runnable, its vruntime is set to min_vruntime
```

```c
// In task_struct:
struct sched_entity se;      // CFS scheduling entity
// se.vruntime: accumulated virtual runtime

// Nice values → weights (lower nice = more weight = more CPU)
// nice -20 → weight 88761
// nice   0 → weight 1024 (baseline)
// nice +19 → weight 15

// Set task's nice value
set_user_nice(current, nice);

// Set scheduling policy
sched_setscheduler(task, SCHED_NORMAL, &param);
```

## Task States

**Kernel 5.14+:** Use `task->__state`
**Pre-5.14:** Use `task->state`

| State | Value | Meaning |
|---|---|---|
| `TASK_RUNNING` | 0 | On run queue (runnable or running) |
| `TASK_INTERRUPTIBLE` | 1 | Sleeping, wakes on signal |
| `TASK_UNINTERRUPTIBLE` | 2 | Sleeping, does NOT wake on signal (D state) |
| `__TASK_STOPPED` | 4 | Stopped by SIGSTOP or debugger |
| `__TASK_TRACED` | 8 | Being traced (ptrace) |
| `TASK_DEAD` | 64 | Exiting |
| `TASK_WAKEKILL` | 128 | Wakes on fatal signals |
| `TASK_WAKING` | 256 | Being woken up (transition) |
| `TASK_NOLOAD` | 512 | Not counted in load average |
| `TASK_NEW` | 2048 | Created but not yet runnable |

```c
// Setting task state (kernel 5.14+)
WRITE_ONCE(task->__state, TASK_INTERRUPTIBLE);

// Older kernels:
task->state = TASK_INTERRUPTIBLE;

// Preferred safe wrapper:
set_current_state(TASK_INTERRUPTIBLE);
```

**D state (uninterruptible sleep):** Tasks in `TASK_UNINTERRUPTIBLE` are waiting for I/O that cannot be interrupted. This contributes to load average but not to CPU usage. Extended D state usually means a storage or NFS issue.

## Wait Queues

```c
#include <linux/wait.h>

// Declare a wait queue
DECLARE_WAIT_QUEUE_HEAD(my_wq);

// Sleep until condition is true (interruptible)
int ret = wait_event_interruptible(my_wq, condition);
if (ret == -ERESTARTSYS) {
    /* interrupted by signal */
}

// Uninterruptible sleep (avoid if possible)
wait_event(my_wq, condition);

// With timeout
long ret = wait_event_interruptible_timeout(my_wq, condition,
                                            msecs_to_jiffies(1000));
// ret: 0 = timed out, -ERESTARTSYS = signal, positive = remaining jiffies

// Wake up waiters
wake_up(&my_wq);              // wake one
wake_up_all(&my_wq);          // wake all
wake_up_interruptible(&my_wq); // wake interruptible only
```

**Pattern: Producer-consumer with wait queue**
```c
// Producer
data = produce();
mutex_lock(&data_lock);
list_add_tail(&data->list, &data_list);
mutex_unlock(&data_lock);
wake_up_interruptible(&data_wq);

// Consumer (runs as a kernel thread)
while (!kthread_should_stop()) {
    wait_event_interruptible(data_wq,
        !list_empty(&data_list) || kthread_should_stop());

    while (!list_empty(&data_list)) {
        mutex_lock(&data_lock);
        data = list_first_entry(&data_list, struct data, list);
        list_del(&data->list);
        mutex_unlock(&data_lock);
        process(data);
    }
}
```

## Workqueues (Deferred Work)

Workqueues allow deferring work to process context from interrupt context.

```c
#include <linux/workqueue.h>

// Define work item
struct my_work {
    struct work_struct work;
    int data;
};

// Work handler function
static void my_work_fn(struct work_struct *work) {
    struct my_work *w = container_of(work, struct my_work, work);
    // process w->data
    kfree(w);
}

// Schedule work (from IRQ handler or anywhere)
struct my_work *w = kmalloc(sizeof(*w), GFP_ATOMIC);
INIT_WORK(&w->work, my_work_fn);
w->data = 42;
schedule_work(&w->work);  // add to system workqueue

// Delayed work
DECLARE_DELAYED_WORK(my_delayed_work, my_work_fn);
schedule_delayed_work(&my_delayed_work, msecs_to_jiffies(100));
cancel_delayed_work_sync(&my_delayed_work);
```

**Custom workqueue (for isolation):**
```c
struct workqueue_struct *my_wq;
my_wq = create_singlethread_workqueue("my_wq");  // single thread
// or:
my_wq = alloc_workqueue("my_wq", WQ_UNBOUND, 0);  // unbound threads

queue_work(my_wq, &my_work);
flush_workqueue(my_wq);
destroy_workqueue(my_wq);
```

## Softirqs and Tasklets

**Softirqs:** Fixed set of software interrupts, run from `do_softirq()`. Used by networking, timers, etc.

**Tasklets:** Built on softirqs, easier API. Same-CPU serialization guaranteed.

```c
#include <linux/interrupt.h>

// Tasklet
static void my_tasklet_fn(struct tasklet_struct *t)
{
    struct my_dev *dev = from_tasklet(dev, t, tasklet);
    process_data(dev);
}

struct my_dev {
    struct tasklet_struct tasklet;
    ...
};

// Init
tasklet_setup(&dev->tasklet, my_tasklet_fn);

// Schedule from IRQ handler
tasklet_schedule(&dev->tasklet);

// Kill on cleanup
tasklet_kill(&dev->tasklet);
```

## Kernel Threads

```c
#include <linux/kthread.h>

static int my_thread_fn(void *data)
{
    struct my_data *d = data;

    while (!kthread_should_stop()) {
        // do work
        schedule_timeout_interruptible(HZ);  // sleep 1 second
    }
    return 0;
}

// Create and start
struct task_struct *task;
task = kthread_run(my_thread_fn, data, "my_thread_%d", id);
if (IS_ERR(task)) {
    err = PTR_ERR(task);
    goto err;
}

// Stop (waits for thread to exit)
kthread_stop(task);
```

## CPU Hotplug

```c
// Register CPU hotplug callback
cpuhp_setup_state(CPUHP_AP_ONLINE_DYN,
                  "my_module:online",
                  my_cpu_up,    // called when CPU comes online
                  my_cpu_down); // called when CPU goes offline
```

## Preemption Control

```c
// Disable preemption (use with care — must be very brief)
preempt_disable();
/* access per-CPU data without worrying about migration */
preempt_enable();

// Check if preemption is enabled
preemptible()  // returns true if schedule() can be called

// Get current CPU (safe only with preemption disabled or IRQs off)
int cpu = smp_processor_id();
int cpu = get_cpu();     // disables preemption
put_cpu();               // re-enables preemption
```

## Scheduling Utilities

```c
// Voluntarily yield the CPU
cond_resched();          // reschedule if needed (good in long loops)
schedule();              // unconditional reschedule

// Sleep for a duration
msleep(100);             // sleep 100ms (interruptible)
msleep_interruptible(100);  // same but wakes on signal
usleep_range(900, 1100); // sleep 0.9-1.1ms (more accurate than msleep)
mdelay(100);             // busy-wait 100ms (no sleep, for atomic context)

// Jiffies (timer ticks)
unsigned long j = jiffies;               // current jiffies
unsigned long future = jiffies + HZ;     // 1 second from now
if (time_after(jiffies, future)) { ... } // time comparison (handles wrap)
```
