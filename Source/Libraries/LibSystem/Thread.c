// Threads: start, end, join, attributes, and thread-local variables.
//
// A thread's mapping holds, from the bottom, a guard page, the stack, its
// struct thread and its thread-local variables. The host starts it with
// bsdthread_create at thread_entry.
#include "Thread.h"

// Filled by the runner (Source/Runner.rs) before any guest code runs.
struct template {
    const char *from;
    size_t size;
    size_t offset;
};

enum {
    THREAD_SIGNATURE = 0x54485244,
    ATTRIBUTE_SIGNATURE = 0x54484441,
    START_CUSTOM = 0x01000000, // PTHREAD_START_CUSTOM
    PAGE = 16384,
    DEFAULT_STACK_SIZE = 512 * 1024,
    MINIMUM_STACK_SIZE = PAGE, // PTHREAD_STACK_MIN
    CREATE_JOINABLE = 1,
    CREATE_DETACHED = 2,
    CANCEL_ENABLE = 1,
    CANCEL_DEFERRED = 2,
    INHERIT_SCHED = 1,
    SCHED_OTHER = 1,
    SCOPE_SYSTEM = 1,
};

// struct thread's `state`. Exactly one of join, detach and the thread's own
// end sees a change that makes it free the mapping.
enum { JOINABLE = 0, DETACHED = 1, ENDED = 2, JOINING = 3 };

static struct thread main_thread = {
    .signature = THREAD_SIGNATURE,
    .link = &all_threads,
    .cancel_state = CANCEL_ENABLE,
    .cancel_type = CANCEL_DEFERRED,
};
struct thread *all_threads = &main_thread;
struct lock threads_lock;
static uint32_t live_threads = 1;

static size_t align_up(size_t size, size_t alignment) {
    return (size + alignment - 1) & -alignment;
}

// A new table has all of the old one, so the count is read first.
static void copy_templates(char *locals) {
    size_t count = __atomic_load_n(&idunn_startup.template_count, __ATOMIC_ACQUIRE);
    const struct template *templates = __atomic_load_n(&idunn_startup.templates, __ATOMIC_ACQUIRE);
    for (size_t i = 0; i < count; i++) {
        memcpy(locals + templates[i].offset, templates[i].from, templates[i].size);
    }
}

// Every block has room for more. A thread that starts meanwhile may copy a new
// template a second time, before its own code runs.
void add_templates(const struct template *templates, size_t count, size_t first) {
    acquire(&threads_lock);
    __atomic_store_n(&idunn_startup.templates, templates, __ATOMIC_RELEASE);
    __atomic_store_n(&idunn_startup.template_count, count, __ATOMIC_RELEASE);
    for (struct thread *thread = all_threads; thread; thread = thread->next) {
        for (size_t i = first; i < count; i++) {
            memcpy(thread->locals + templates[i].offset, templates[i].from, templates[i].size);
        }
    }
    release(&threads_lock);
}

// The compiler calls the function in a variable's descriptor to get its
// address. It may change only x0, x16 and x17. The loader made the offset in
// the descriptor count from the start of the thread's block.
EXPORT __attribute__((naked)) void _tlv_bootstrap(void) {
    __asm__("mrs x16, tpidrro_el0\n\t"
            "ldur x16, [x16, %0]\n\t"
            "ldr x17, [x0, #16]\n\t"
            "add x0, x16, x17\n\t"
            "ret"
            :
            : "i"((long)offsetof(struct thread, locals) - (long)offsetof(struct thread, values)));
}

struct local_destructor {
    struct local_destructor *next;
    void (*function)(void *);
    void *object;
};

// C++ registers the destructors of thread_local objects here.
EXPORT void _tlv_atexit(void (*function)(void *), void *object) {
    struct local_destructor *entry = malloc(sizeof *entry);
    if (!entry) abort();
    struct thread *self = current_thread();
    *entry = (struct local_destructor){self->local_destructors, function, object};
    self->local_destructors = entry;
}

void forget_other_threads(void) {
    struct thread *self = current_thread();
    all_threads = self;
    self->next = NULL;
    self->link = &all_threads;
    live_threads = 1;
}

void run_local_destructors(void) {
    struct thread *self = current_thread();
    struct local_destructor *entry;
    while ((entry = self->local_destructors)) {
        self->local_destructors = entry->next;
        void (*function)(void *) = entry->function;
        void *object = entry->object;
        free(entry);
        function(object);
    }
}

// Ends the calling thread without touching its stack, which another thread
// may free as soon as it sees that this one ended.
static NORETURN void leave(struct thread *self) {
    register uint32_t *state __asm__("x9") = &self->state;
    register void *mapping __asm__("x10") = self->mapping;
    register size_t size __asm__("x11") = self->mapping_size;
    __asm__ volatile(// No port any more before pthread_join returns, as in Apple's
                     // kernel: a call of the emulator, see Syscalls.c.
                     "mov x16, #5\n\t"
                     "svc #0x55\n\t"
                     "mov w8, %w[ended]\n\t"
                     "swpal w8, w8, [x9]\n\t"
                     "cmp w8, %w[detached]\n\t"
                     "b.eq 1f\n\t"
                     // Wake who waits in pthread_join: ulock_wake(
                     // UL_COMPARE_AND_WAIT | ULF_WAKE_ALL | ULF_NO_ERRNO).
                     "mov w0, #0x101\n\t"
                     "movk w0, #0x100, lsl #16\n\t"
                     "mov x1, x9\n\t"
                     "mov x2, #0\n\t"
                     "mov x16, #516\n\t"
                     "svc #0x80\n\t"
                     "mov x10, #0\n\t"
                     "mov x11, #0\n\t"
                     // bsdthread_terminate unmaps a detached thread's memory.
                     "1: mov x0, x10\n\t"
                     "mov x1, x11\n\t"
                     "mov x2, #0\n\t"
                     "mov x3, #0\n\t"
                     "mov x16, #361\n\t"
                     "svc #0x80\n\t"
                     "brk #1"
                     :
                     : [ended] "i"(ENDED), [detached] "i"(DETACHED), "r"(state), "r"(mapping),
                       "r"(size)
                     : "x0", "x1", "x2", "x3", "x8", "x16", "memory", "cc");
    __builtin_unreachable();
}

static void leave_list(struct thread *thread) {
    acquire(&threads_lock);
    *thread->link = thread->next;
    if (thread->next) thread->next->link = thread->link;
    release(&threads_lock);
}

EXPORT NORETURN void pthread_exit(void *result) {
    struct thread *self = current_thread();
    self->result = result;
    for (struct cleanup *entry; (entry = self->cleanup_stack);) {
        self->cleanup_stack = entry->next;
        entry->routine(entry->argument);
    }
    run_local_destructors();
    run_key_destructors(self);
    free(self->load_error);
    self->load_error = NULL;
    free(self->host);
    self->host = NULL;
    for (int i = 0; i < ENTRY_COUNT; i++) {
        free(self->entries[i]);
        self->entries[i] = NULL;
    }
    if (self->reply_port) mig_dealloc_reply_port(self->reply_port);
    leave_list(self);
    // The process ends with its last thread.
    if (__atomic_sub_fetch(&live_threads, 1, __ATOMIC_ACQ_REL) == 0) exit(0);
    disable_signals(); // pthread_join returns before the thread is gone
    leave(self);
}

// Before anything that needs current_thread, such as errno.
static void set_current_thread(struct thread *self) {
    self->values[SLOT_SELF] = self;
    self->values[SLOT_ERRNO] = &self->error_number;
    set_thread_pointer(self->values);
}

static void set_port(struct thread *self, unsigned port) {
    self->port = port;
    self->values[SLOT_PORT] = (void *)(uintptr_t)port;
}

// The kernel starts every new thread here. The registers after these repeat
// what struct thread has.
static NORETURN void thread_entry(struct thread *self, unsigned port) {
    set_current_thread(self);
    set_port(self, port);
    self->id = thread_selfid();
    copy_templates(self->locals);
    pthread_exit(self->start(self->argument));
}

void start_main_thread(void) {
    struct thread *self = &main_thread;
    size_t alignment = idunn_startup.locals_alignment;
    if (idunn_startup.locals_size) {
        size_t size = align_up(idunn_startup.locals_size, PAGE);
        char *locals = mmap(NULL, size, PROT_READ_WRITE, MAP_PRIVATE_ANON, -1, 0);
        // Mappings are aligned to pages, which is the largest alignment.
        if (locals == MAP_FAILED || alignment > PAGE) __builtin_trap();
        copy_templates(locals);
        self->locals = locals;
    }
    self->stack_top = idunn_startup.stack_top;
    self->stack_size = idunn_startup.stack_size;
    set_current_thread(self);
    self->id = thread_selfid();
    set_port(self, mach_thread_self());
    bsdthread_register(thread_entry);
}

EXPORT int pthread_create(struct thread **result, const pthread_attr_t *attributes,
                          void *(*start)(void *), void *argument) {
    size_t stack_size = DEFAULT_STACK_SIZE, guard_size = PAGE;
    void *stack_top = NULL;
    int detached = 0;
    if (attributes) {
        if (attributes->signature != ATTRIBUTE_SIGNATURE) return EINVAL;
        stack_size = attributes->stack_size;
        guard_size = align_up(attributes->guard_size, PAGE);
        stack_top = attributes->stack_top;
        detached = attributes->detached == CREATE_DETACHED;
    }
    // A stack that the program brings is used as it is.
    if (stack_top) guard_size = 0;

    size_t alignment = idunn_startup.locals_alignment;
    size_t own_stack = stack_top ? 0 : align_up(stack_size, PAGE);
    size_t locals_at =
        align_up(guard_size + own_stack + sizeof(struct thread), alignment ? alignment : 16);
    size_t size = align_up(locals_at + idunn_startup.locals_size, PAGE);
    if (size < stack_size && !stack_top) return EAGAIN;
    int saved = errno;
    char *mapping = mmap(NULL, size, PROT_READ_WRITE, MAP_PRIVATE_ANON, -1, 0);
    if (mapping == MAP_FAILED) {
        errno = saved;
        return EAGAIN;
    }
    if (guard_size) mprotect(mapping, guard_size, 0);

    struct thread *thread = (struct thread *)(mapping + guard_size + own_stack);
    *thread = (struct thread){
        .signature = THREAD_SIGNATURE,
        .cancel_state = CANCEL_ENABLE,
        .cancel_type = CANCEL_DEFERRED,
        .locals = mapping + locals_at,
        .state = detached ? DETACHED : JOINABLE,
        .start = start,
        .argument = argument,
        .mapping = mapping,
        .mapping_size = size,
        .stack_top = stack_top ? stack_top : thread,
        .stack_size = stack_top ? stack_size : own_stack,
    };
    // Before the thread can run and end.
    *result = thread;
    __atomic_add_fetch(&live_threads, 1, __ATOMIC_RELAXED);
    acquire(&threads_lock);
    thread->next = all_threads;
    thread->link = &all_threads;
    if (all_threads) all_threads->link = &thread->next;
    all_threads = thread;
    release(&threads_lock);
    if (bsdthread_create((void *)start, argument, thread->stack_top, thread, START_CUSTOM)) {
        __atomic_sub_fetch(&live_threads, 1, __ATOMIC_RELAXED);
        leave_list(thread);
        munmap(mapping, size);
        errno = saved;
        return EAGAIN;
    }
    return 0;
}

EXPORT int pthread_join(struct thread *thread, void **result) {
    if (!thread || thread->signature != THREAD_SIGNATURE) return ESRCH;
    if (thread == current_thread()) return EDEADLK;
    // JOINING keeps a second join out. The thread's end replaces it.
    uint32_t state = JOINABLE;
    if (!__atomic_compare_exchange_n(&thread->state, &state, JOINING, 0, __ATOMIC_ACQUIRE,
                                     __ATOMIC_ACQUIRE)) {
        if (state != ENDED) return EINVAL;
    }
    while (__atomic_load_n(&thread->state, __ATOMIC_ACQUIRE) != ENDED) {
        wait_on(&thread->state, JOINING, NULL);
    }
    if (result) *result = thread->result;
    thread->signature = 0;
    if (thread->mapping) munmap(thread->mapping, thread->mapping_size);
    return 0;
}

EXPORT int pthread_detach(struct thread *thread) {
    if (!thread || thread->signature != THREAD_SIGNATURE) return ESRCH;
    uint32_t state = JOINABLE;
    if (__atomic_compare_exchange_n(&thread->state, &state, DETACHED, 0, __ATOMIC_ACQ_REL,
                                    __ATOMIC_ACQUIRE)) {
        return 0;
    }
    return state == ENDED ? pthread_join(thread, NULL) : EINVAL;
}

// Take threads_lock if this is a thread that has not ended. Programs also ask about NULL
// and old threads (libpthread's _pthread_validate_thread_and_list_lock).
static _Bool lock_if_alive(const struct thread *thread) {
    if (!thread) return 0;
    acquire(&threads_lock);
    for (const struct thread *known = all_threads; known; known = known->next) {
        if (known == thread) return 1;
    }
    release(&threads_lock);
    return 0;
}

// The results for a thread that is not there are those of libpthread's pthread.c.
EXPORT struct thread *pthread_self(void) { return current_thread(); }
EXPORT int pthread_equal(struct thread *left, struct thread *right) { return left == right; }
EXPORT unsigned pthread_mach_thread_np(struct thread *thread) {
    if (thread == current_thread()) return thread->port;
    if (!lock_if_alive(thread)) return 0;
    unsigned port = thread->port;
    release(&threads_lock);
    return port;
}
EXPORT int pthread_main_np(void) { return current_thread() == &main_thread; }
EXPORT int pthread_is_threaded_np(void) {
    return __atomic_load_n(&live_threads, __ATOMIC_RELAXED) > 1;
}
EXPORT void *pthread_get_stackaddr_np(struct thread *thread) {
    if (thread == current_thread()) return thread->stack_top;
    if (!lock_if_alive(thread)) return (void *)ESRCH;
    void *top = thread->stack_top;
    release(&threads_lock);
    return top;
}
EXPORT size_t pthread_get_stacksize_np(struct thread *thread) {
    if (!thread) return ESRCH;
    if (thread == current_thread()) return thread->stack_size;
    if (!lock_if_alive(thread)) return 512 * 1024;
    size_t size = thread->stack_size;
    release(&threads_lock);
    return size;
}

EXPORT int pthread_threadid_np(struct thread *thread, uint64_t *id) {
    if (!id) return EINVAL;
    if (!thread || thread == current_thread()) {
        *id = current_thread()->id;
        return 0;
    }
    if (!lock_if_alive(thread)) return ESRCH;
    *id = thread->id;
    release(&threads_lock);
    return 0;
}

EXPORT int pthread_setname_np(const char *name) {
    struct thread *self = current_thread();
    size_t size = strlen(name);
    if (size >= sizeof self->name) return ENAMETOOLONG;
    memcpy(self->name, name, size + 1);
    return 0;
}
EXPORT int pthread_getname_np(struct thread *thread, char *name, size_t size) {
    if (thread == current_thread()) {
        strlcpy(name, thread->name, size);
        return 0;
    }
    if (!lock_if_alive(thread)) return ESRCH;
    strlcpy(name, thread->name, size);
    release(&threads_lock);
    return 0;
}

// Priorities have no effect.
EXPORT int pthread_set_qos_class_self_np(unsigned quality, int priority) {
    (void)quality;
    (void)priority;
    return 0;
}
EXPORT unsigned qos_class_self(void) { return 0x15; } // QOS_CLASS_DEFAULT
EXPORT int pthread_getschedparam(struct thread *thread, int *policy, int *parameters) {
    (void)thread;
    if (policy) *policy = SCHED_OTHER;
    if (parameters) *parameters = 31;
    return 0;
}
EXPORT int pthread_setschedparam(struct thread *thread, int policy, const int *parameters) {
    (void)thread;
    (void)policy;
    (void)parameters;
    return 0;
}

// There is no pthread_cancel, so these only remember the setting.
EXPORT int pthread_setcancelstate(int state, int *old) {
    struct thread *self = current_thread();
    if (old) *old = self->cancel_state;
    self->cancel_state = state;
    return 0;
}
EXPORT int pthread_setcanceltype(int type, int *old) {
    struct thread *self = current_thread();
    if (old) *old = self->cancel_type;
    self->cancel_type = type;
    return 0;
}
EXPORT void pthread_testcancel(void) {}

// Attributes

EXPORT int pthread_attr_init(pthread_attr_t *attributes) {
    *attributes = (pthread_attr_t){
        .signature = ATTRIBUTE_SIGNATURE,
        .stack_size = DEFAULT_STACK_SIZE,
        .guard_size = PAGE,
        .detached = CREATE_JOINABLE,
        .inherit = INHERIT_SCHED,
        .policy = SCHED_OTHER,
        .scope = SCOPE_SYSTEM,
        .priority = 31,
    };
    return 0;
}
EXPORT int pthread_attr_destroy(pthread_attr_t *attributes) {
    if (attributes->signature != ATTRIBUTE_SIGNATURE) return EINVAL;
    attributes->signature = 0;
    return 0;
}
EXPORT int pthread_attr_setstacksize(pthread_attr_t *attributes, size_t size) {
    if (size < MINIMUM_STACK_SIZE || size % PAGE) return EINVAL;
    attributes->stack_size = size;
    return 0;
}
EXPORT int pthread_attr_getstacksize(const pthread_attr_t *attributes, size_t *size) {
    *size = attributes->stack_size;
    return 0;
}
// `address` is the lowest one here, and the highest in the older function.
EXPORT int pthread_attr_setstack(pthread_attr_t *attributes, void *address, size_t size) {
    if (size < MINIMUM_STACK_SIZE || (uintptr_t)address % PAGE || size % PAGE) return EINVAL;
    attributes->stack_top = (char *)address + size;
    attributes->stack_size = size;
    return 0;
}
EXPORT int pthread_attr_getstack(const pthread_attr_t *attributes, void **address, size_t *size) {
    *address = attributes->stack_top ? (char *)attributes->stack_top - attributes->stack_size : NULL;
    *size = attributes->stack_size;
    return 0;
}
EXPORT int pthread_attr_setstackaddr(pthread_attr_t *attributes, void *address) {
    if ((uintptr_t)address % PAGE) return EINVAL;
    attributes->stack_top = address;
    return 0;
}
EXPORT int pthread_attr_getstackaddr(const pthread_attr_t *attributes, void **address) {
    *address = attributes->stack_top;
    return 0;
}
EXPORT int pthread_attr_setguardsize(pthread_attr_t *attributes, size_t size) {
    if (size % PAGE) return EINVAL;
    attributes->guard_size = size;
    return 0;
}
EXPORT int pthread_attr_getguardsize(const pthread_attr_t *attributes, size_t *size) {
    *size = attributes->guard_size;
    return 0;
}
EXPORT int pthread_attr_setdetachstate(pthread_attr_t *attributes, int state) {
    if (state != CREATE_JOINABLE && state != CREATE_DETACHED) return EINVAL;
    attributes->detached = state;
    return 0;
}
EXPORT int pthread_attr_getdetachstate(const pthread_attr_t *attributes, int *state) {
    *state = attributes->detached;
    return 0;
}
// These are only remembered.
EXPORT int pthread_attr_setinheritsched(pthread_attr_t *attributes, int inherit) {
    attributes->inherit = inherit;
    return 0;
}
EXPORT int pthread_attr_getinheritsched(const pthread_attr_t *attributes, int *inherit) {
    *inherit = attributes->inherit;
    return 0;
}
EXPORT int pthread_attr_setschedpolicy(pthread_attr_t *attributes, int policy) {
    attributes->policy = policy;
    return 0;
}
EXPORT int pthread_attr_getschedpolicy(const pthread_attr_t *attributes, int *policy) {
    *policy = attributes->policy;
    return 0;
}
EXPORT int pthread_attr_setschedparam(pthread_attr_t *attributes, const int *parameters) {
    attributes->priority = *parameters;
    return 0;
}
EXPORT int pthread_attr_getschedparam(const pthread_attr_t *attributes, int *parameters) {
    *parameters = attributes->priority;
    return 0;
}
EXPORT int pthread_attr_setscope(pthread_attr_t *attributes, int scope) {
    attributes->scope = scope;
    return 0;
}
EXPORT int pthread_attr_getscope(const pthread_attr_t *attributes, int *scope) {
    *scope = attributes->scope;
    return 0;
}
EXPORT int pthread_attr_set_qos_class_np(pthread_attr_t *attributes, unsigned quality,
                                         int priority) {
    (void)attributes;
    (void)quality;
    (void)priority;
    return 0;
}
