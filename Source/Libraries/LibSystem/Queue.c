// Queues and the threads that work for them.
//
// A queue starts a piece of work when its rules allow it, and passes it on to its
// target. At the end of each chain is a global queue, whose work the pool's
// threads do, or the main queue, which runs in the main thread's run loop.
#include "Dispatch.h"

struct work {
    struct work *next;
    struct call call;
    struct work *inner; // instead of a call: work of a queue that this one is the target of
    struct queue *queue;
    struct group *group;
    _Bool is_barrier;
};
struct specific {
    struct specific *next;
    const void *key;
    void *value;
    function_t *destroy;
};
enum type { NORMAL, GLOBAL, MAIN };
struct queue {
    struct object object;
    enum type type;
    const char *label;
    unsigned quality; // an index into the pool's lists
    struct lock lock;
    struct work *first, **last;
    _Bool is_serial, is_inactive;
    _Bool is_exclusive; // what runs is alone
    uint32_t running, suspended;
    struct thread *owner; // the thread that runs a serial queue's work
    struct specific *specifics;
};

// What the thread runs, for dispatch_get_specific and similar questions.
struct frame {
    struct queue *queue;
    struct frame *parent;
};

// ---- The queues that are always there ----

#define FOREVER {queue_class, STATIC_OBJECT, QUEUE, NULL, NULL, NULL}
#define GLOBAL_QUEUE(index, name)                                                                  \
    {.object = FOREVER, .type = GLOBAL, .label = "com.apple.root." name, .quality = index}
#define GLOBAL_PAIR(index, name)                                                                   \
    {GLOBAL_QUEUE(index, name), GLOBAL_QUEUE(index, name ".overcommit")}
enum { QUALITY_COUNT = 6, DEFAULT_QUALITY = 2 };
static const unsigned qualities[QUALITY_COUNT] = {0x21, 0x19, 0x15, 0x11, 0x09, 0x05}; // qos_class_t
static struct queue global_queues[QUALITY_COUNT][2] = {
    GLOBAL_PAIR(0, "user-interactive-qos"), GLOBAL_PAIR(1, "user-initiated-qos"),
    GLOBAL_PAIR(2, "default-qos"),          GLOBAL_PAIR(3, "utility-qos"),
    GLOBAL_PAIR(4, "background-qos"),       GLOBAL_PAIR(5, "maintenance-qos"),
};
#define DEFAULT_QUEUE (&global_queues[DEFAULT_QUALITY][0])
EXPORT struct queue _dispatch_main_q = {
    .object = FOREVER,
    .type = MAIN,
    .label = "com.apple.main-thread",
    .last = &_dispatch_main_q.first,
    .is_serial = 1,
};

// By class, or by the older priorities.
EXPORT struct queue *dispatch_get_global_queue(long identifier, unsigned long flags) {
    if (flags & ~2ul) return NULL;
    unsigned class = identifier == 2 ? 0x19 : identifier == 0 ? 0x15 : identifier == -2 ? 0x11 :
                     identifier == INT16_MIN ? 0x09 : (unsigned)identifier;
    for (unsigned i = 0; i < QUALITY_COUNT; i++) {
        if (qualities[i] == class) return &global_queues[i][flags != 0];
    }
    return NULL;
}
struct queue *default_target(struct queue *queue) { return queue ? queue : DEFAULT_QUEUE; }

// ---- The pool ----

// As many threads as processors work at once. If all of them are busy and no work
// gets started for a while, they probably wait for something, and one is added.
enum { MOST_WORKERS = 255, IDLE_SECONDS = 5 };
static struct {
    struct lock lock;
    struct work *first[QUALITY_COUNT], **last[QUALITY_COUNT];
    uint32_t pending, workers, idle, waking, signal;
    uint64_t started, seen; // how much work was taken, and how much at the last look
} pool;

int pthread_create(struct thread **thread, const pthread_attr_t *attributes,
                   void *(*start)(void *), void *argument);
int pthread_detach(struct thread *thread);
int pthread_main_np(void);

static void run_step(struct work *work);

static void *work_for_pool(void *unused) {
    (void)unused;
    uint32_t all = UINT32_MAX;
    sigprocmask(1, &all, NULL); // the program's own threads get its signals
    acquire(&pool.lock);
    for (;;) {
        while (!pool.pending) {
            uint32_t signal = pool.signal;
            uint64_t limit = IDLE_SECONDS * 1000000000ull;
            pool.idle++;
            release(&pool.lock);
            int is_late = wait_on(&pool.signal, signal, &limit);
            acquire(&pool.lock);
            pool.idle--;
            if (pool.waking) pool.waking--;
            if (is_late && !pool.pending) {
                pool.workers--;
                release(&pool.lock);
                return NULL;
            }
        }
        unsigned quality = 0;
        while (!pool.first[quality]) quality++;
        struct work *work = pool.first[quality];
        if (!(pool.first[quality] = work->next)) pool.last[quality] = NULL;
        pool.pending--;
        pool.started++;
        release(&pool.lock);
        run_step(work);
        acquire(&pool.lock);
    }
}
static void add_worker(void) { // with the lock
    pool.workers++;
    release(&pool.lock);
    struct thread *thread;
    _Bool has_failed = pthread_create(&thread, NULL, work_for_pool, NULL) != 0;
    if (!has_failed) pthread_detach(thread);
    acquire(&pool.lock);
    if (has_failed && !--pool.workers) crash("no thread could be created");
}
static uint32_t processor_count(void) {
    static uint32_t count;
    if (!count) {
        int value = 0;
        size_t size = sizeof value;
        count = sysctlbyname("hw.activecpu", &value, &size, NULL, 0) || value < 1 ? 1 : (uint32_t)value;
    }
    return count;
}
static void push_to_pool(struct work *work, unsigned quality) {
    work->next = NULL;
    acquire(&pool.lock);
    *(pool.last[quality] ? pool.last[quality] : &pool.first[quality]) = work;
    pool.last[quality] = &work->next;
    pool.pending++;
    _Bool wakes = pool.idle > pool.waking, is_full = 0;
    if (wakes) {
        pool.waking++;
        pool.signal++;
    } else if (pool.workers < processor_count()) {
        add_worker();
    } else {
        is_full = 1;
    }
    release(&pool.lock);
    if (wakes) wake_one(&pool.signal);
    if (is_full) watch_workers();
}
_Bool add_worker_if_stuck(void) {
    acquire(&pool.lock);
    _Bool has_work = pool.pending != 0;
    if (has_work && pool.started == pool.seen && pool.workers < MOST_WORKERS) add_worker();
    pool.seen = pool.started;
    release(&pool.lock);
    return has_work;
}
void forget_workers(void) {
    memset(&pool, 0, sizeof pool);
    _dispatch_main_q.lock = (struct lock){0};
    forget_manager();
}

// ---- Running work ----

// The next piece that may start now. With the lock.
static struct work *take(struct queue *queue) {
    struct work *work = queue->first;
    if (!work || queue->suspended || queue->is_exclusive) return NULL;
    _Bool is_exclusive = queue->is_serial || work->is_barrier;
    if (is_exclusive && queue->running) return NULL;
    if (!(queue->first = work->next)) queue->last = &queue->first;
    queue->running++;
    queue->is_exclusive = is_exclusive;
    return work;
}
static void finish(struct queue *queue) { // with the lock
    queue->owner = NULL;
    queue->running--;
    queue->is_exclusive = 0;
}

static void enqueue(struct queue *queue, struct work *work);
static struct work *new_work(void) {
    struct work *work = calloc(1, sizeof *work);
    if (!work) abort();
    return work;
}
static void (*wake_main)(void);

// Pass on all that may start.
static void pump(struct queue *queue) {
    if (queue->type == MAIN) {
        void (*wake)(void) = __atomic_load_n(&wake_main, __ATOMIC_ACQUIRE);
        if (wake) wake();
        return;
    }
    for (;;) {
        acquire(&queue->lock);
        struct work *work = take(queue);
        struct queue *target = queue->object.target;
        if (work) dispatch_retain(target);
        release(&queue->lock);
        if (!work) return;
        if (target->type == GLOBAL) {
            push_to_pool(work, target->quality);
        } else {
            struct work *outer = new_work();
            outer->inner = work;
            enqueue(target, outer);
        }
        dispatch_release(target);
    }
}
// Work keeps its queue.
static void enqueue(struct queue *queue, struct work *work) {
    dispatch_retain(queue);
    work->queue = queue;
    work->next = NULL;
    if (queue->type == GLOBAL) return push_to_pool(work, queue->quality);
    acquire(&queue->lock);
    *queue->last = work;
    queue->last = &work->next;
    release(&queue->lock);
    pump(queue);
}

static void run_work(struct queue *queue, struct work *work) {
    struct thread *self = current_thread();
    struct frame frame = {queue, self->queue_frame};
    self->queue_frame = &frame;
    if (queue->is_serial) queue->owner = self;
    if (work->inner) {
        run_step(work->inner);
    } else {
        run_call(work->call);
    }
    self->queue_frame = frame.parent;
    if (work->group) dispatch_group_leave(work->group);
    free(work);
}
// Run work that its queue has started, on the thread of the queue's target. The
// thread goes on with the queue's next work, but not forever.
static void run_step(struct work *work) {
    struct queue *queue = work->queue;
    if (queue->type == GLOBAL) return run_work(queue, work);
    for (int left = 64; work; left--) {
        run_work(queue, work);
        acquire(&queue->lock);
        finish(queue);
        work = left ? take(queue) : NULL;
        release(&queue->lock);
        if (work) dispatch_release(queue);
    }
    pump(queue);
    dispatch_release(queue);
}

void submit(struct queue *queue, struct call call, struct group *group, _Bool is_barrier) {
    struct work *work = new_work();
    work->call = call;
    work->group = group;
    work->is_barrier = is_barrier;
    enqueue(queue, work);
}

// ---- The main queue ----

// For the main thread's run loop, which is in Foundation. It says how to wake it
// up, and calls the second function each time around.
EXPORT void idunn_on_main_queue(void (*wake)(void)) {
    __atomic_store_n(&wake_main, wake, __ATOMIC_RELEASE);
}
// Runs what is there now. Returns whether that was anything.
EXPORT _Bool idunn_run_main_queue(void) {
    struct queue *queue = &_dispatch_main_q;
    acquire(&queue->lock);
    size_t count = 0;
    for (struct work *work = queue->first; work; work = work->next) count++;
    release(&queue->lock);
    _Bool has_run = 0;
    for (; count; count--) {
        acquire(&queue->lock);
        struct work *work = take(queue);
        release(&queue->lock);
        if (!work) return has_run; // it runs already, further up the stack
        has_run = 1;
        run_work(queue, work);
        acquire(&queue->lock);
        finish(queue);
        _Bool has_more = queue->first != NULL;
        release(&queue->lock);
        if (count == 1 && has_more) pump(queue);
    }
    return has_run;
}
static uint32_t main_signal;
static void signal_main(void) {
    __atomic_add_fetch(&main_signal, 1, __ATOMIC_SEQ_CST);
    wake_one(&main_signal);
}
EXPORT NORETURN void dispatch_main(void) {
    if (!pthread_main_np()) crash("dispatch_main() must be called on the main thread");
    idunn_on_main_queue(signal_main);
    for (;;) {
        uint32_t seen = __atomic_load_n(&main_signal, __ATOMIC_SEQ_CST);
        if (!idunn_run_main_queue()) wait_on(&main_signal, seen, NULL);
    }
}

// ---- Making queues ----

// An attribute is a place in this table, whose first one programs know by name.
// NULL is a serial queue with nothing special.
struct attribute {
    struct object object;
};
enum { ACTIVITIES = 2, QUALITIES = QUALITY_COUNT + 1, FREQUENCIES = 3 };
enum { ATTRIBUTE_COUNT = 2 * ACTIVITIES * QUALITIES * FREQUENCIES };
EXPORT struct attribute _dispatch_queue_attr_concurrent[ATTRIBUTE_COUNT] = {
    [0 ... ATTRIBUTE_COUNT - 1] = {{queue_attr_class, STATIC_OBJECT, ATTRIBUTE, NULL, NULL, NULL}}};
struct choice {
    unsigned is_serial, is_inactive, quality, frequency; // quality: 0, or an index plus one
};
static struct choice choice_of(const struct attribute *attribute) {
    if (!attribute) return (struct choice){1, 0, 0, 0};
    unsigned index = (unsigned)(attribute - _dispatch_queue_attr_concurrent);
    if (index >= ATTRIBUTE_COUNT) crash("Invalid queue attribute");
    return (struct choice){index % 2, index / 2 % 2, index / 4 % QUALITIES, index / 4 / QUALITIES};
}
static struct attribute *attribute_for(struct choice choice) {
    unsigned index = choice.frequency * QUALITIES + choice.quality;
    return &_dispatch_queue_attr_concurrent[index * 4 + choice.is_inactive * 2 + choice.is_serial];
}
EXPORT struct attribute *dispatch_queue_attr_make_with_qos_class(const struct attribute *attribute,
                                                                 unsigned class, int priority) {
    (void)priority;
    struct choice choice = choice_of(attribute);
    choice.quality = 0;
    for (unsigned i = 0; i < QUALITY_COUNT; i++) {
        if (qualities[i] == class) choice.quality = i + 1;
    }
    return attribute_for(choice);
}
EXPORT struct attribute *dispatch_queue_attr_make_initially_inactive(const struct attribute *attribute) {
    struct choice choice = choice_of(attribute);
    choice.is_inactive = 1;
    return attribute_for(choice);
}
// Every call has its own pool here, whatever the choice is.
EXPORT struct attribute *
dispatch_queue_attr_make_with_autorelease_frequency(const struct attribute *attribute,
                                                    unsigned long frequency) {
    struct choice choice = choice_of(attribute);
    choice.frequency = frequency < FREQUENCIES ? (unsigned)frequency : 0;
    return attribute_for(choice);
}

EXPORT struct queue *dispatch_queue_create_with_target(const char *label,
                                                       const struct attribute *attribute,
                                                       struct queue *target)
    __asm__("_dispatch_queue_create_with_target$V2");
struct queue *dispatch_queue_create_with_target(const char *label, const struct attribute *attribute,
                                                struct queue *target) {
    struct choice choice = choice_of(attribute);
    struct queue *queue = new_object(QUEUE, sizeof *queue);
    if (label && !(queue->label = strdup(label))) abort();
    queue->last = &queue->first;
    queue->quality = choice.quality ? choice.quality - 1 : DEFAULT_QUALITY;
    queue->is_serial = choice.is_serial;
    queue->is_inactive = choice.is_inactive;
    queue->suspended = choice.is_inactive;
    queue->object.target = target ? target : &global_queues[queue->quality][0];
    dispatch_retain(queue->object.target);
    return queue;
}
EXPORT struct queue *dispatch_queue_create(const char *label, const struct attribute *attribute) {
    return dispatch_queue_create_with_target(label, attribute, NULL);
}
void dispose_queue(struct queue *queue) {
    if (queue->suspended) crash("Release of a suspended object");
    for (struct specific *next, *one = queue->specifics; one; one = next) {
        next = one->next;
        if (one->destroy && one->value) {
            submit(DEFAULT_QUEUE, (struct call){one->destroy, one->value, 0}, NULL, 0);
        }
        free(one);
    }
    free((void *)queue->label);
}

void suspend_queue(struct queue *queue) {
    if (queue->type != NORMAL) return;
    acquire(&queue->lock);
    queue->suspended++;
    release(&queue->lock);
}
void activate_queue(struct queue *queue) {
    acquire(&queue->lock);
    if (queue->is_inactive) queue->suspended--;
    queue->is_inactive = 0;
    release(&queue->lock);
    pump(queue);
}
void resume_queue(struct queue *queue) {
    if (queue->type != NORMAL) return;
    acquire(&queue->lock);
    if (!queue->suspended) crash("Over-resume of an object");
    queue->suspended--;
    queue->is_inactive = 0;
    release(&queue->lock);
    pump(queue);
}
void retarget_queue(struct queue *queue, struct queue *target) {
    dispatch_retain(target);
    acquire(&queue->lock);
    struct queue *old = queue->object.target;
    queue->object.target = target;
    release(&queue->lock);
    dispatch_release(old);
}

// ---- Questions ----

// The queue that the thread works for. The main thread is always the main
// queue's.
static struct queue *current_queue(void) {
    struct frame *frame = current_thread()->queue_frame;
    return frame ? frame->queue : pthread_main_np() ? &_dispatch_main_q : NULL;
}
static _Bool is_on(const struct queue *queue) {
    if (queue == &_dispatch_main_q && pthread_main_np()) return 1;
    for (struct frame *frame = current_thread()->queue_frame; frame; frame = frame->parent) {
        for (struct queue *at = frame->queue; at; at = at->object.target) {
            if (at == queue) return 1;
        }
    }
    return 0;
}
// Old and discouraged. Elsewhere it is the default queue.
EXPORT struct queue *dispatch_get_current_queue(void) { return default_target(current_queue()); }
EXPORT const char *dispatch_queue_get_label(struct queue *queue) {
    if (!queue) queue = current_queue();
    return queue && queue->label ? queue->label : "";
}
EXPORT unsigned dispatch_queue_get_qos_class(struct queue *queue, int *priority) {
    if (priority) *priority = 0;
    return qualities[queue->quality];
}
EXPORT void dispatch_assert_queue(struct queue *queue) __asm__("_dispatch_assert_queue$V2");
void dispatch_assert_queue(struct queue *queue) {
    if (!is_on(queue)) crash("Assertion failed: Block was expected to execute on another queue");
}
EXPORT void dispatch_assert_queue_not(struct queue *queue) __asm__("_dispatch_assert_queue_not$V2");
void dispatch_assert_queue_not(struct queue *queue) {
    if (is_on(queue)) crash("Assertion failed: Block was not expected to execute on this queue");
}
EXPORT void dispatch_assert_queue_barrier(struct queue *queue) {
    if (!is_on(queue) || !queue->is_exclusive) {
        crash("Assertion failed: Block was expected to act as a barrier");
    }
}

EXPORT void dispatch_queue_set_specific(struct queue *queue, const void *key, void *value,
                                        function_t *destroy) {
    if (!key) return;
    acquire(&queue->lock);
    struct specific *one = queue->specifics;
    while (one && one->key != key) one = one->next;
    if (!one) {
        if (!(one = calloc(1, sizeof *one))) abort();
        one->key = key;
        one->next = queue->specifics;
        queue->specifics = one;
    }
    struct specific old = *one;
    one->value = value;
    one->destroy = destroy;
    release(&queue->lock);
    if (old.destroy && old.value) {
        submit(DEFAULT_QUEUE, (struct call){old.destroy, old.value, 0}, NULL, 0);
    }
}
EXPORT void *dispatch_queue_get_specific(struct queue *queue, const void *key) {
    void *value = NULL;
    acquire(&queue->lock);
    for (struct specific *one = queue->specifics; one; one = one->next) {
        if (one->key == key) value = one->value;
    }
    release(&queue->lock);
    return value;
}
EXPORT void *dispatch_get_specific(const void *key) {
    for (struct queue *queue = current_queue(); queue; queue = queue->object.target) {
        void *value = dispatch_queue_get_specific(queue, key);
        if (value) return value;
    }
    return NULL;
}

// ---- Asynchronous calls ----

EXPORT void dispatch_async(struct queue *queue, block_t block) { submit(queue, call_block(block), NULL, 0); }
EXPORT void dispatch_async_f(struct queue *queue, void *context, function_t *function) {
    submit(queue, (struct call){function, context, 0}, NULL, 0);
}
// A task of Swift's concurrency. Its first pointer leads to a table with the function that runs it
// (DispatchClassMetadata in swift/ABI/Metadata.h). The queue has the priority already.
struct swift_job {
    const struct {
        void *others[5];
        unsigned long type;
        void (*run)(struct swift_job *job, void *context, unsigned flags);
    } *kind;
};
static void run_swift_job(void *job) { ((struct swift_job *)job)->kind->run(job, NULL, 0); }
EXPORT void dispatch_async_swift_job(struct queue *queue, struct swift_job *job, unsigned class) {
    (void)class;
    dispatch_async_f(queue, job, run_swift_job);
}
EXPORT void dispatch_barrier_async(struct queue *queue, block_t block) {
    submit(queue, call_block(block), NULL, 1);
}
EXPORT void dispatch_barrier_async_f(struct queue *queue, void *context, function_t *function) {
    submit(queue, (struct call){function, context, 0}, NULL, 1);
}

// ---- Synchronous calls ----

// A thread that waits for its turn. A worker holds the queue for it meanwhile, so
// that the call can run on the thread that asked.
struct turn {
    enum { WAITING, GRANTED, OVER } state;
    uint32_t users;
};
static struct turn *new_turn(void) { // for the waiting thread and the one that grants it
    struct turn *turn = malloc(sizeof *turn);
    if (!turn) abort();
    *turn = (struct turn){WAITING, 2};
    return turn;
}
static void leave_turn(struct turn *turn) {
    if (__atomic_sub_fetch(&turn->users, 1, __ATOMIC_ACQ_REL) == 0) free(turn);
}
static void set_turn(struct turn *turn, uint32_t state) {
    __atomic_store_n((uint32_t *)&turn->state, state, __ATOMIC_RELEASE);
    wake_all((uint32_t *)&turn->state);
}
static void wait_while(struct turn *turn, uint32_t state) {
    while (__atomic_load_n((uint32_t *)&turn->state, __ATOMIC_ACQUIRE) == state) {
        wait_on((uint32_t *)&turn->state, state, NULL);
    }
}
static void grant_turn(void *argument) {
    struct turn *turn = argument;
    set_turn(turn, GRANTED);
    wait_while(turn, GRANTED);
    leave_turn(turn);
}

static _Bool ends_at_main(struct queue *queue) {
    while (queue->object.target) queue = queue->object.target;
    return queue->type == MAIN;
}

struct main_call {
    struct call call;
    struct turn *turn;
};
static void run_main_call(void *argument) {
    struct main_call *call = argument;
    struct turn *turn = call->turn;
    // Afterwards `call` is gone, with the stack of the thread that waits.
    call->call.function(call->call.argument);
    set_turn(turn, OVER);
    leave_turn(turn);
}

// Run a call inside of a queue and of all its targets, on this thread.
static void run_inside(struct queue *queue, struct call call, _Bool is_barrier) {
    if (queue->type == GLOBAL) return call.function(call.argument);
    struct thread *self = current_thread();
    _Bool is_exclusive = queue->is_serial || is_barrier;
    acquire(&queue->lock);
    _Bool is_free = !queue->first && !queue->suspended && !queue->is_exclusive &&
                    !(is_exclusive && queue->running);
    if (is_free) {
        queue->running++;
        queue->is_exclusive = is_exclusive;
        if (queue->is_serial) queue->owner = self;
        struct queue *target = queue->object.target;
        dispatch_retain(target);
        release(&queue->lock);
        run_inside(target, call, 0);
        dispatch_release(target);
        acquire(&queue->lock);
        finish(queue);
        release(&queue->lock);
        return pump(queue);
    }
    release(&queue->lock);
    // The worker that grants the turn is inside of all targets.
    struct turn *turn = new_turn();
    submit(queue, (struct call){grant_turn, turn, 0}, NULL, is_barrier);
    wait_while(turn, WAITING);
    if (queue->is_serial) queue->owner = self;
    call.function(call.argument);
    // Before the worker goes on: this thread may come back at once.
    if (queue->is_serial) queue->owner = NULL;
    set_turn(turn, OVER);
    leave_turn(turn);
}

static void sync(struct queue *queue, struct call call, _Bool is_barrier) {
    struct thread *self = current_thread();
    if (queue->owner == self || (queue->type == MAIN && pthread_main_np())) {
        crash("dispatch_sync called on queue already owned by current thread");
    }
    if (ends_at_main(queue)) {
        // Only the main thread can do this.
        struct turn *turn = new_turn();
        struct main_call main_call = {call, turn};
        submit(queue, (struct call){run_main_call, &main_call, 0}, NULL, is_barrier);
        wait_while(turn, WAITING);
        return leave_turn(turn);
    }
    dispatch_retain(queue);
    struct frame frame = {queue, self->queue_frame};
    self->queue_frame = &frame;
    run_inside(queue, call, is_barrier);
    self->queue_frame = frame.parent;
    dispatch_release(queue);
}
static void call_the_block(void *block) { ((block_t)block)(); }
#define SYNC(name, is_barrier)                                                                     \
    EXPORT void name(struct queue *queue, block_t block) {                                         \
        sync(queue, (struct call){call_the_block, (void *)block, 0}, is_barrier);                  \
    }                                                                                              \
    EXPORT void name##_f(struct queue *queue, void *context, function_t *function) {               \
        sync(queue, (struct call){function, context, 0}, is_barrier);                              \
    }
SYNC(dispatch_sync, 0)
SYNC(dispatch_barrier_sync, 1)
SYNC(dispatch_async_and_wait, 0)
SYNC(dispatch_barrier_async_and_wait, 1)

// ---- Loops ----

// The calling thread takes part, so this ends even if no worker is free.
struct loop {
    void (*function)(void *context, size_t index);
    void *context;
    size_t count, next, done;
    uint32_t users, is_over;
};
static void leave_loop(struct loop *loop) {
    if (__atomic_sub_fetch(&loop->users, 1, __ATOMIC_ACQ_REL) == 0) free(loop);
}
static void run_loop(void *argument) {
    struct loop *loop = argument;
    size_t index;
    while ((index = __atomic_fetch_add(&loop->next, 1, __ATOMIC_RELAXED)) < loop->count) {
        loop->function(loop->context, index);
        if (__atomic_add_fetch(&loop->done, 1, __ATOMIC_ACQ_REL) == loop->count) {
            __atomic_store_n(&loop->is_over, 1, __ATOMIC_RELEASE);
            wake_all(&loop->is_over);
        }
    }
    leave_loop(loop);
}
EXPORT void dispatch_apply_f(size_t count, struct queue *queue, void *context,
                             void (*function)(void *context, size_t index)) {
    if (!count) return;
    struct loop *loop = calloc(1, sizeof *loop);
    if (!loop) abort();
    *loop = (struct loop){.function = function, .context = context, .count = count, .users = 2};
    // NULL is DISPATCH_APPLY_AUTO. A serial queue runs everything on this thread.
    queue = default_target(queue);
    size_t helpers = processor_count() - 1;
    if (helpers >= count) helpers = count - 1;
    if (queue->is_serial) helpers = 0;
    loop->users += (uint32_t)helpers;
    for (; helpers; helpers--) submit(queue, (struct call){run_loop, loop, 0}, NULL, 0);
    if (queue->type == GLOBAL) {
        run_loop(loop);
    } else {
        sync(queue, (struct call){run_loop, loop, 0}, 0);
    }
    while (!__atomic_load_n(&loop->is_over, __ATOMIC_ACQUIRE)) wait_on(&loop->is_over, 0, NULL);
    leave_loop(loop);
}
static void run_indexed(void *block, size_t index) { ((void (^)(size_t))block)(index); }
EXPORT void dispatch_apply(size_t count, struct queue *queue, void (^block)(size_t index)) {
    dispatch_apply_f(count, queue, (void *)block, run_indexed);
}

// ---- Vouchers ----

// They tell the kernel for whom a thread works. There are none, as in libdispatch's own voucher.c
// for systems without them.
EXPORT void *voucher_copy(void) { return NULL; }
EXPORT void *voucher_adopt(void *voucher) { return voucher; }
