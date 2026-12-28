// Grand Central Dispatch: objects, times, semaphores, groups and dispatch_once.
// Queues are in Queue.c, and what waits for timers and files in Source.c.
#include "Dispatch.h"

uint64_t mach_absolute_time(void);

struct semaphore {
    struct object object;
    uint32_t value;
    uint32_t waiting; // threads that may sleep until `value` changes
};

// ---- Objects ----

NORETURN void crash(const char *reason) {
    fprintf(__stderrp, "BUG IN CLIENT OF LIBDISPATCH: %s\n", reason);
    abort();
}

// Room for the classes. libobjc makes them, and nothing looks at them without it.
#define CLASS(name) EXPORT void *name##_class[5] __asm__("_OBJC_CLASS_$_OS_dispatch_" #name)
CLASS(semaphore);
CLASS(group);
CLASS(queue);
CLASS(queue_attr);
CLASS(source);
CLASS(data);
#undef CLASS
EXPORT void *log_class[5];

// libobjc's functions for associated objects and weak references, pools and descriptions.
static struct object_functions {
    void (*destruct)(void *object);
    void *(*push_pool)(void);
    void (*pop_pool)(void *pool);
    const char *(*describe)(void *object);
} functions;
EXPORT void idunn_use_dispatch_objects(const struct object_functions *new) { functions = *new; }

void *new_object(enum kind kind, size_t size) {
    static void *const classes[] = {semaphore_class,  group_class,  queue_class,
                                    queue_attr_class, source_class, data_class,  log_class};
    struct object *object = calloc(1, size);
    if (!object) abort();
    object->class = classes[kind];
    object->references = 1;
    object->kind = kind;
    return object;
}
EXPORT _Bool idunn_dispatch_try_retain(void *object) __asm__("_idunn_dispatch_try_retain");
_Bool idunn_dispatch_try_retain(void *object) { return try_retain(object); }
_Bool try_retain(void *pointer) {
    uint32_t *references = &((struct object *)pointer)->references;
    uint32_t old = __atomic_load_n(references, __ATOMIC_RELAXED);
    do {
        if (!old) return 0;
        if (old == STATIC_OBJECT) return 1;
    } while (!__atomic_compare_exchange_n(references, &old, old + 1, 1, __ATOMIC_RELAXED,
                                          __ATOMIC_RELAXED));
    return 1;
}
static void dispose_group(struct group *group);
void dispose_data(void *data);
void dispose_log(void *log);

EXPORT void dispatch_retain(void *object) {
    if (!try_retain(object)) crash("Resurrection of an object");
}
EXPORT void dispatch_release(void *pointer) {
    struct object *object = pointer;
    if (__atomic_load_n(&object->references, __ATOMIC_RELAXED) == STATIC_OBJECT) return;
    uint32_t old = __atomic_fetch_sub(&object->references, 1, __ATOMIC_ACQ_REL);
    if (!old) crash("Over-release of an object");
    if (old != 1) return;
    switch (object->kind) {
    case GROUP: dispose_group(pointer); break;
    case QUEUE: dispose_queue(pointer); break;
    case SOURCE: dispose_source(pointer); break;
    case DATA: dispose_data(pointer); break;
    case LOG: dispose_log(pointer); break;
    default: break;
    }
    if (functions.destruct) functions.destruct(object);
    if (object->finalizer && object->context) {
        submit(default_target(object->target), (struct call){object->finalizer, object->context, 0},
               NULL, 0);
    }
    if (object->target) dispatch_release(object->target);
    free(object);
}

// Every object of libSystem is one of these.
EXPORT void *os_retain(void *object) {
    if (object) dispatch_retain(object);
    return object;
}
EXPORT void os_release(void *object) {
    if (object) dispatch_release(object);
}

EXPORT void dispatch_set_context(struct object *object, void *context) { object->context = context; }
EXPORT void *dispatch_get_context(struct object *object) { return object->context; }
EXPORT void dispatch_set_finalizer_f(struct object *object, function_t *finalizer) {
    object->finalizer = finalizer;
}
#define FOR_BOTH(name)                                                                             \
    EXPORT void dispatch_##name(struct object *object) {                                           \
        if (object->kind == QUEUE) name##_queue((struct queue *)object);                           \
        if (object->kind == SOURCE) name##_source(object);                                         \
    }
FOR_BOTH(suspend)
FOR_BOTH(resume)
FOR_BOTH(activate)

EXPORT void dispatch_set_target_queue(struct object *object, struct queue *target) {
    target = default_target(target);
    if (object->references == STATIC_OBJECT) crash("The target of a global queue cannot change");
    if (object->kind == QUEUE) return retarget_queue((struct queue *)object, target);
    dispatch_retain(target);
    struct queue *old = __atomic_exchange_n(&object->target, target, __ATOMIC_ACQ_REL);
    if (old) dispatch_release(old);
}

EXPORT void dispatch_debugv(struct object *object, const char *pattern, va_list arguments) {
    fprintf(__stderrp, "%p (%u users): ", (void *)object, object->references);
    vfprintf(__stderrp, pattern, arguments);
    fputc('\n', __stderrp);
}
EXPORT void dispatch_debug(struct object *object, const char *pattern, ...) {
    va_list arguments;
    va_start(arguments, pattern);
    dispatch_debugv(object, pattern, arguments);
    va_end(arguments);
}

void describe_object(void *object, void (*use)(void *context, const char *text), void *context) {
    if (!object || !functions.describe) return use(context, NULL);
    void *pool = functions.push_pool();
    use(context, functions.describe(object));
    functions.pop_pool(pool);
}

struct call call_block(block_t block) { return (struct call){NULL, _Block_copy(block), 1}; }

// Objects that a call puts into a pool go when it is over.
void run_call(struct call call) {
    void *pool = functions.push_pool ? functions.push_pool() : NULL;
    if (call.is_block) {
        ((block_t)call.argument)();
        _Block_release(call.argument);
    } else {
        call.function(call.argument);
    }
    if (functions.pop_pool) functions.pop_pool(pool);
}

// ---- Times ----

// The highest two bits tell the clock: 11 for the wall clock, whose times are negative, and 10
// for the one that also counts while the computer sleeps (libdispatch shims/time.h). That one is
// the same as mach_absolute_time here, as in Clock.c.
#define CONTINUOUS (1ull << 63)
static int is_wall_time(uint64_t time) { return time >> 62 == 3; }
static int is_continuous_time(uint64_t time) { return time >> 62 == 2; }

static uint64_t wall_clock(void) {
    struct timespec now;
    clock_gettime(CLOCK_REALTIME, &now);
    return (uint64_t)now.tv_sec * 1000000000 + (uint64_t)now.tv_nsec;
}

// A time `delta` nanoseconds later. What is too late is never, and what is
// before the start of the clock is its start.
static uint64_t add(uint64_t time, int64_t delta) {
    int64_t sum;
    if (__builtin_add_overflow((int64_t)time, delta, &sum)) return delta > 0 ? TIME_FOREVER : 1;
    return sum < 1 ? 1 : (uint64_t)sum;
}
static uint64_t to_wall_time(uint64_t nanoseconds) {
    return nanoseconds == TIME_FOREVER ? TIME_FOREVER : -nanoseconds;
}

EXPORT uint64_t dispatch_time(uint64_t when, int64_t delta) {
    if (when == TIME_FOREVER) return TIME_FOREVER;
    if (when == WALL_TIME_NOW) return to_wall_time(add(wall_clock(), delta));
    if (is_wall_time(when)) return to_wall_time(add(-when, delta));
    if (is_continuous_time(when)) {
        uint64_t start = when == CONTINUOUS ? mach_absolute_time() : when - CONTINUOUS;
        uint64_t time = add(start, delta);
        return time >> 62 ? TIME_FOREVER : time + CONTINUOUS;
    }
    return add(when == TIME_NOW ? mach_absolute_time() : when, delta);
}
EXPORT uint64_t dispatch_walltime(const struct timespec *when, int64_t delta) {
    uint64_t start = when ? (uint64_t)when->tv_sec * 1000000000 + (uint64_t)when->tv_nsec
                          : wall_clock();
    return to_wall_time(add(start, delta));
}

// How long it is until then.
uint64_t time_left(uint64_t when) {
    if (when == TIME_NOW || when == CONTINUOUS) return 0;
    if (when == TIME_FOREVER) return TIME_FOREVER;
    uint64_t now = is_wall_time(when) ? wall_clock() : mach_absolute_time();
    uint64_t end = is_wall_time(when) ? -when : is_continuous_time(when) ? when - CONTINUOUS : when;
    return end > now ? end - now : 0;
}

// ---- Semaphores ----

EXPORT struct semaphore *dispatch_semaphore_create(long value) {
    if (value < 0) return NULL;
    struct semaphore *semaphore = new_object(SEMAPHORE, sizeof *semaphore);
    semaphore->value = (uint32_t)value;
    return semaphore;
}

static int take(struct semaphore *semaphore) {
    uint32_t value = __atomic_load_n(&semaphore->value, __ATOMIC_SEQ_CST);
    while (value) {
        if (__atomic_compare_exchange_n(&semaphore->value, &value, value - 1, 0, __ATOMIC_SEQ_CST,
                                        __ATOMIC_SEQ_CST)) {
            return 1;
        }
    }
    return 0;
}

// Returns 0, or something else if the time is over.
EXPORT long dispatch_semaphore_wait(struct semaphore *semaphore, uint64_t timeout) {
    if (take(semaphore)) return 0;
    if (timeout == TIME_NOW) return ETIMEDOUT;
    __atomic_fetch_add(&semaphore->waiting, 1, __ATOMIC_SEQ_CST);
    int taken;
    while (!(taken = take(semaphore))) {
        uint64_t left = timeout == TIME_FOREVER ? 0 : time_left(timeout);
        if (timeout != TIME_FOREVER && !left) break;
        wait_on(&semaphore->value, 0, timeout == TIME_FOREVER ? NULL : &left);
    }
    __atomic_fetch_sub(&semaphore->waiting, 1, __ATOMIC_SEQ_CST);
    return taken ? 0 : ETIMEDOUT;
}

// Returns whether a thread waited.
EXPORT long dispatch_semaphore_signal(struct semaphore *semaphore) {
    __atomic_fetch_add(&semaphore->value, 1, __ATOMIC_SEQ_CST);
    if (!__atomic_load_n(&semaphore->waiting, __ATOMIC_SEQ_CST)) return 0;
    wake_one(&semaphore->value);
    return 1;
}

// ---- Groups ----

struct notification {
    struct notification *next;
    struct queue *queue;
    struct call call;
};
struct group {
    struct object object;
    struct lock lock;
    uint32_t count;
    uint32_t round; // goes up when the count gets to zero
    struct notification *first, **last;
};

EXPORT struct group *dispatch_group_create(void) {
    struct group *group = new_object(GROUP, sizeof *group);
    group->last = &group->first;
    return group;
}
static void dispose_group(struct group *group) {
    if (group->count) crash("Release of a group while in use");
}
// A group that is in use keeps itself.
EXPORT void dispatch_group_enter(struct group *group) {
    acquire(&group->lock);
    if (!group->count++) dispatch_retain(group);
    release(&group->lock);
}
EXPORT void dispatch_group_leave(struct group *group) {
    acquire(&group->lock);
    if (!group->count) crash("Unbalanced call to dispatch_group_leave()");
    if (--group->count) return release(&group->lock);
    struct notification *notification = group->first;
    group->first = NULL;
    group->last = &group->first;
    __atomic_add_fetch(&group->round, 1, __ATOMIC_RELEASE);
    release(&group->lock);
    wake_all(&group->round);
    while (notification) {
        struct notification *next = notification->next;
        submit(notification->queue, notification->call, NULL, 0);
        dispatch_release(notification->queue);
        free(notification);
        notification = next;
    }
    dispatch_release(group);
}
EXPORT long dispatch_group_wait(struct group *group, uint64_t timeout) {
    acquire(&group->lock);
    uint32_t round = group->round;
    _Bool is_empty = !group->count;
    release(&group->lock);
    while (!is_empty && __atomic_load_n(&group->round, __ATOMIC_ACQUIRE) == round) {
        uint64_t left = timeout == TIME_FOREVER ? 0 : time_left(timeout);
        if (timeout != TIME_FOREVER && !left) return ETIMEDOUT;
        wait_on(&group->round, round, timeout == TIME_FOREVER ? NULL : &left);
    }
    return 0;
}
static void notify(struct group *group, struct queue *queue, struct call call) {
    acquire(&group->lock);
    if (group->count) {
        struct notification *notification = malloc(sizeof *notification);
        if (!notification) abort();
        dispatch_retain(queue);
        *notification = (struct notification){NULL, queue, call};
        *group->last = notification;
        group->last = &notification->next;
        return release(&group->lock);
    }
    release(&group->lock);
    submit(queue, call, NULL, 0);
}
EXPORT void dispatch_group_notify(struct group *group, struct queue *queue, block_t block) {
    notify(group, queue, call_block(block));
}
EXPORT void dispatch_group_notify_f(struct group *group, struct queue *queue, void *context,
                                    function_t *function) {
    notify(group, queue, (struct call){function, context, 0});
}
EXPORT void dispatch_group_async(struct group *group, struct queue *queue, block_t block) {
    dispatch_group_enter(group);
    submit(queue, call_block(block), group, 0);
}
EXPORT void dispatch_group_async_f(struct group *group, struct queue *queue, void *context,
                                   function_t *function) {
    dispatch_group_enter(group);
    submit(queue, (struct call){function, context, 0}, group, 0);
}

// ---- Once ----

// Inline code in programs compares the whole word with -1, which is "done".
enum { ONCE_RUNNING = 1, ONCE_AWAITED = 2 };
EXPORT void dispatch_once_f(long *once, void *context, function_t *function) {
    uint32_t *state = (uint32_t *)once, old = 0;
    if (__atomic_compare_exchange_n(state, &old, ONCE_RUNNING, 0, __ATOMIC_ACQUIRE,
                                    __ATOMIC_ACQUIRE)) {
        function(context);
        old = (uint32_t)__atomic_exchange_n(once, -1l, __ATOMIC_ACQ_REL);
        if (old == ONCE_AWAITED) wake_all(state);
        return;
    }
    while (old != UINT32_MAX) {
        if (old == ONCE_RUNNING &&
            !__atomic_compare_exchange_n(state, &old, ONCE_AWAITED, 0, __ATOMIC_ACQUIRE,
                                         __ATOMIC_ACQUIRE)) {
            continue;
        }
        wait_on(state, ONCE_AWAITED, NULL);
        old = __atomic_load_n(state, __ATOMIC_ACQUIRE);
    }
}
static void run_block(void *block) { ((block_t)block)(); }
EXPORT void dispatch_once(long *once, block_t block) { dispatch_once_f(once, (void *)block, run_block); }

// ---- Blocks with more ----

// A block that can be waited for and cancelled. It has the layout of a compiled
// block, already on the heap, and its function tells it from others.
struct block_object {
    void *isa;
    int flags, reserved;
    void (*invoke)(struct block_object *block);
    const struct block_descriptor *descriptor;
    block_t work;
    struct group *done;
    uint32_t is_cancelled, has_run;
};
struct block_descriptor {
    unsigned long reserved, size;
    void (*copy)(void *to, const void *from);
    void (*dispose)(struct block_object *block);
};
extern void *_NSConcreteMallocBlock[32];

static void run_block_object(struct block_object *block) {
    if (!__atomic_load_n(&block->is_cancelled, __ATOMIC_ACQUIRE)) block->work();
    if (!__atomic_exchange_n(&block->has_run, 1, __ATOMIC_ACQ_REL)) dispatch_group_leave(block->done);
}
static void copy_nothing(void *to, const void *from) { (void)to, (void)from; }
static void dispose_block_object(struct block_object *block) {
    if (!block->has_run) dispatch_group_leave(block->done);
    _Block_release((void *)block->work);
    dispatch_release(block->done);
}
EXPORT block_t dispatch_block_create(unsigned long flags, block_t work) {
    (void)flags; // priorities, which have no effect
    static const struct block_descriptor descriptor = {0, sizeof(struct block_object), copy_nothing,
                                                       dispose_block_object};
    enum { ON_HEAP = 1 << 24, HAS_HELPERS = 1 << 25, ONE_USER = 2 }; // see Blocks.c
    struct block_object *block = malloc(sizeof *block);
    if (!block) abort();
    *block = (struct block_object){_NSConcreteMallocBlock, ON_HEAP | HAS_HELPERS | ONE_USER, 0,
                                   run_block_object, &descriptor, (block_t)_Block_copy((void *)work),
                                   dispatch_group_create(), 0, 0};
    dispatch_group_enter(block->done);
    return (block_t)(void *)block;
}
EXPORT block_t dispatch_block_create_with_qos_class(unsigned long flags, unsigned class, int priority,
                                                    block_t work) {
    (void)class, (void)priority;
    return dispatch_block_create(flags, work);
}
static struct block_object *block_object(block_t block) {
    struct block_object *object = (struct block_object *)(void *)block;
    if (object->invoke != run_block_object) crash("Invalid block object");
    return object;
}
EXPORT long dispatch_block_wait(block_t block, uint64_t timeout) {
    return dispatch_group_wait(block_object(block)->done, timeout);
}
EXPORT void dispatch_block_notify(block_t block, struct queue *queue, block_t next) {
    dispatch_group_notify(block_object(block)->done, queue, next);
}
EXPORT void dispatch_block_cancel(block_t block) {
    __atomic_store_n(&block_object(block)->is_cancelled, 1, __ATOMIC_RELEASE);
}
EXPORT long dispatch_block_testcancel(block_t block) {
    return __atomic_load_n(&block_object(block)->is_cancelled, __ATOMIC_ACQUIRE);
}
EXPORT void dispatch_block_perform(unsigned long flags, block_t block) {
    (void)flags;
    block();
}
