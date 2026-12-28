// Dispatch sources: events that a queue gets calls for. One thread, the manager,
// waits for all timers and files.
#include "Dispatch.h"

struct poll_entry {
    int fd;
    short events, results;
};
int poll(void *entries, unsigned count, int milliseconds);
int pipe(int fds[2]);
int pthread_create(struct thread **thread, const pthread_attr_t *attributes,
                   void *(*start)(void *), void *argument);
int pthread_detach(struct thread *thread);
enum { CAN_READ = 1, CAN_WRITE = 4, FD_CLOEXEC = 1, F_SETFD = 2, F_SETFL = 4, O_NONBLOCK = 4 };
#define FIONREAD 0x4004667f

// What a program names a type by is the address of one of these.
struct source_type {
    enum event { TIMER, READ, WRITE, ADD, OR, REPLACE } event;
};
#define TYPE(name, event) EXPORT const struct source_type _dispatch_source_type_##name = {event}
TYPE(timer, TIMER);
TYPE(read, READ);
TYPE(write, WRITE);
TYPE(data_add, ADD);
TYPE(data_or, OR);
TYPE(data_replace, REPLACE);
#undef TYPE

enum handler { ON_REGISTRATION, ON_EVENT, ON_CANCEL, HANDLER_COUNT };
struct source {
    struct object object;
    struct lock lock;
    enum event event;
    uint64_t handle, mask;
    struct call handlers[HANDLER_COUNT];
    uint64_t pending, data; // for the next call, and for this one
    uint32_t suspended;
    _Bool is_inactive, is_registered, is_cancelled, has_ended;
    _Bool has_event; // the data can be 0, as at the end of a file
    _Bool is_busy; // a call is in the queue or runs
    // The rest belongs to the manager's lock.
    _Bool is_watched; // a file that the manager waits for
    uint64_t when, interval; // of a timer
    struct source *next;
    _Bool is_listed;
};
// A call at some time, of dispatch_after.
struct later {
    struct later *next;
    uint64_t when;
    struct queue *queue;
    struct call call;
};

static struct {
    struct lock lock;
    _Bool has_thread, watches_workers, is_polling;
    uint32_t signal;
    int wake[2];
    struct source *sources;
    struct later *calls;
} manager;

static void *manage(void *unused);

// Let the manager look at its lists again. With the lock.
static void wake_manager(void) {
    if (!manager.has_thread) {
        manager.has_thread = 1;
        struct thread *thread;
        if (pthread_create(&thread, NULL, manage, NULL)) crash("no thread could be created");
        pthread_detach(thread);
        return;
    }
    __atomic_add_fetch(&manager.signal, 1, __ATOMIC_SEQ_CST);
    if (manager.is_polling) {
        (void)write(manager.wake[1], "", 1);
    } else {
        wake_one(&manager.signal);
    }
}
void watch_workers(void) {
    acquire(&manager.lock);
    if (!manager.watches_workers) {
        manager.watches_workers = 1;
        wake_manager();
    }
    release(&manager.lock);
}
void forget_manager(void) { memset(&manager, 0, sizeof manager); }

// ---- Calls to handlers ----

static void run_source(void *argument);

// Put a call into the queue if there is a reason for one. With the source's lock.
static void kick(struct source *source) {
    if (source->is_busy || source->suspended || source->has_ended) return;
    if (source->is_registered && !source->is_cancelled && !source->has_event) return;
    source->is_busy = 1;
    dispatch_retain(source);
    submit(default_target(source->object.target), (struct call){run_source, source, 0}, NULL, 0);
}
// Runs a handler, which stays for the next time.
static void run_handler(struct source *source, enum handler which) {
    struct call call = source->handlers[which];
    if (call.is_block) {
        call.argument = _Block_copy(call.argument);
    } else if (call.function) {
        call.argument = source->object.context;
    } else {
        return;
    }
    run_call(call);
}
static void drop_handlers(struct source *source) {
    for (int i = 0; i < HANDLER_COUNT; i++) {
        if (source->handlers[i].is_block) _Block_release(source->handlers[i].argument);
        source->handlers[i] = (struct call){0};
    }
}
static void list_source(struct source *source);
static void unlist_source(struct source *source);
static void run_source(void *argument) {
    struct source *source = argument;
    acquire(&source->lock);
    _Bool registers = !source->is_registered && !source->is_cancelled;
    source->is_registered = 1;
    _Bool ends = source->is_cancelled;
    source->has_ended = ends;
    _Bool has_event = !ends && !registers && source->has_event;
    if (has_event) {
        source->data = source->pending;
        source->pending = 0;
        source->has_event = 0;
    }
    release(&source->lock);
    if (ends) {
        unlist_source(source);
        run_handler(source, ON_CANCEL);
        drop_handlers(source);
    } else if (registers) {
        list_source(source);
        run_handler(source, ON_REGISTRATION);
    } else if (has_event) {
        run_handler(source, ON_EVENT);
    }
    // A file that still has something is looked at again only now.
    if (has_event && (source->event == READ || source->event == WRITE)) {
        acquire(&manager.lock);
        if (source->is_listed) {
            source->is_watched = 1;
            wake_manager();
        }
        release(&manager.lock);
    }
    acquire(&source->lock);
    source->is_busy = 0;
    kick(source);
    release(&source->lock);
    dispatch_release(source);
}
static void add_event(struct source *source, uint64_t data) {
    acquire(&source->lock);
    if (!source->is_cancelled) {
        switch (source->event) {
        case TIMER:
        case ADD: source->pending += data; break;
        case OR: source->pending |= data; break;
        default: source->pending = data; break;
        }
        source->has_event = 1;
        kick(source);
    }
    release(&source->lock);
}

// ---- The manager ----

static void list_source(struct source *source) {
    if (source->event > WRITE) return;
    acquire(&manager.lock);
    source->next = manager.sources;
    manager.sources = source;
    source->is_listed = 1;
    source->is_watched = source->event != TIMER;
    wake_manager();
    release(&manager.lock);
}
static void unlist_source(struct source *source) {
    acquire(&manager.lock);
    if (source->is_listed) {
        struct source **link = &manager.sources;
        while (*link != source) link = &(*link)->next;
        *link = source->next;
        source->is_listed = 0;
    }
    release(&manager.lock);
}

// The first timer or call that is due, which gets its next time. Otherwise
// `limit` becomes the time until then. With the lock.
static struct source *due_source(uint64_t *limit, uint64_t *count) {
    for (struct source *source = manager.sources; source; source = source->next) {
        if (source->event != TIMER || source->when == TIME_FOREVER) continue;
        uint64_t left = time_left(source->when);
        if (left) {
            if (left < *limit) *limit = left;
            continue;
        }
        if (!try_retain(source)) continue;
        *count = 1;
        if (source->interval == TIME_FOREVER) {
            source->when = TIME_FOREVER;
        } else {
            // Times that were missed count as well, and the rhythm stays.
            uint64_t late = dispatch_time(TIME_NOW, 0) - source->when;
            if (source->when >> 63) late = 0;
            *count += late / source->interval;
            source->when = dispatch_time(source->when, (int64_t)(*count * source->interval));
        }
        return source;
    }
    return NULL;
}
static struct later *due_call(uint64_t *limit) {
    for (struct later **link = &manager.calls; *link; link = &(*link)->next) {
        struct later *later = *link;
        uint64_t left = time_left(later->when);
        if (!left) {
            *link = later->next;
            return later;
        }
        if (left < *limit) *limit = left;
    }
    return NULL;
}
static size_t count_files(void) {
    size_t count = 0;
    for (struct source *source = manager.sources; source; source = source->next) {
        count += source->is_watched;
    }
    return count;
}

// Wait for files as well. Called with the lock, which it gives up meanwhile.
static void wait_for_files(size_t count, uint64_t limit) {
    if (!manager.wake[1]) {
        if (pipe(manager.wake)) crash("no descriptors are left to wait for files");
        for (int i = 0; i < 2; i++) {
            fcntl(manager.wake[i], F_SETFD, FD_CLOEXEC);
            fcntl(manager.wake[i], F_SETFL, O_NONBLOCK);
        }
    }
    struct poll_entry *entries = calloc(count + 1, sizeof *entries);
    struct source **sources = calloc(count + 1, sizeof *sources);
    if (!entries || !sources) abort();
    entries[0] = (struct poll_entry){manager.wake[0], CAN_READ, 0};
    size_t used = 1;
    for (struct source *source = manager.sources; source; source = source->next) {
        if (!source->is_watched || !try_retain(source)) continue;
        sources[used] = source;
        entries[used++] = (struct poll_entry){(int)source->handle,
                                              source->event == READ ? CAN_READ : CAN_WRITE, 0};
    }
    manager.is_polling = 1;
    release(&manager.lock);
    // Rounded up, so that a timer is due afterwards.
    uint64_t milliseconds = limit == TIME_FOREVER ? 0 : (limit + 999999) / 1000000;
    poll(entries, (unsigned)used, limit == TIME_FOREVER        ? -1
                                  : milliseconds > 1000000     ? 1000000
                                                               : (int)milliseconds);
    char bytes[64];
    while (entries[0].results && read(manager.wake[0], bytes, sizeof bytes) == sizeof bytes) {}
    acquire(&manager.lock);
    manager.is_polling = 0;
    for (size_t i = 1; i < used; i++) {
        if (entries[i].results && sources[i]->is_listed) {
            sources[i]->is_watched = 0;
        } else {
            entries[i].results = 0;
        }
    }
    release(&manager.lock);
    for (size_t i = 1; i < used; i++) {
        if (entries[i].results) {
            // How much there is to read, which is nothing at the end of a file.
            int size = 0;
            if (sources[i]->event == READ) ioctl(entries[i].fd, FIONREAD, &size);
            add_event(sources[i], size > 0 ? (uint64_t)size : sources[i]->event == WRITE);
        }
        dispatch_release(sources[i]);
    }
    free(entries);
    free(sources);
    acquire(&manager.lock);
}

static void *manage(void *unused) {
    (void)unused;
    uint32_t all = UINT32_MAX;
    sigprocmask(1, &all, NULL);
    const uint64_t look_again = 10000000; // at the workers, after 10 ms
    acquire(&manager.lock);
    for (;;) {
        uint32_t signal = __atomic_load_n(&manager.signal, __ATOMIC_SEQ_CST);
        uint64_t limit = TIME_FOREVER, count = 0;
        struct later *later = due_call(&limit);
        struct source *source = later ? NULL : due_source(&limit, &count);
        if (later || source) {
            release(&manager.lock);
            if (later) {
                submit(later->queue, later->call, NULL, 0);
                dispatch_release(later->queue);
                free(later);
            } else {
                add_event(source, count);
                dispatch_release(source);
            }
            acquire(&manager.lock);
            continue;
        }
        _Bool watches = manager.watches_workers;
        if (watches && look_again < limit) limit = look_again;
        size_t files = count_files();
        if (files) {
            wait_for_files(files, limit);
        } else {
            release(&manager.lock);
            wait_on(&manager.signal, signal, limit == TIME_FOREVER ? NULL : &limit);
            acquire(&manager.lock);
        }
        if (watches) {
            manager.watches_workers = 0;
            release(&manager.lock);
            _Bool again = add_worker_if_stuck();
            acquire(&manager.lock);
            if (again) manager.watches_workers = 1;
        }
    }
}

// ---- The public functions ----

static void call_after(uint64_t when, struct queue *queue, struct call call) {
    if (when != TIME_FOREVER && !time_left(when)) return submit(queue, call, NULL, 0);
    struct later *later = malloc(sizeof *later);
    if (!later) abort();
    dispatch_retain(queue);
    *later = (struct later){NULL, when, queue, call};
    acquire(&manager.lock);
    // Calls for the same time keep their order.
    struct later **link = &manager.calls;
    while (*link) link = &(*link)->next;
    *link = later;
    wake_manager();
    release(&manager.lock);
}
EXPORT void dispatch_after(uint64_t when, struct queue *queue, block_t block) {
    call_after(when, queue, call_block(block));
}
EXPORT void dispatch_after_f(uint64_t when, struct queue *queue, void *context, function_t *function) {
    call_after(when, queue, (struct call){function, context, 0});
}

EXPORT struct source *dispatch_source_create(const struct source_type *type, uintptr_t handle,
                                             unsigned long mask, struct queue *queue) {
    if (!type) return NULL;
    struct source *source = new_object(SOURCE, sizeof *source);
    source->event = type->event;
    source->handle = handle;
    source->mask = mask;
    source->when = source->interval = TIME_FOREVER;
    source->is_inactive = 1;
    source->suspended = 1;
    source->object.target = default_target(queue);
    dispatch_retain(source->object.target);
    return source;
}
void dispose_source(void *pointer) {
    struct source *source = pointer;
    if (source->suspended) crash("Release of a suspended object");
    unlist_source(source);
    drop_handlers(source);
}
void suspend_source(void *pointer) {
    struct source *source = pointer;
    acquire(&source->lock);
    source->suspended++;
    release(&source->lock);
}
void resume_source(void *pointer) {
    struct source *source = pointer;
    acquire(&source->lock);
    if (!source->suspended) crash("Over-resume of an object");
    source->suspended--;
    source->is_inactive = 0;
    kick(source);
    release(&source->lock);
}
void activate_source(void *pointer) {
    if (((struct source *)pointer)->is_inactive) resume_source(pointer);
}

static void set_handler(struct source *source, enum handler which, struct call call) {
    acquire(&source->lock);
    struct call old = source->handlers[which];
    source->handlers[which] = call;
    release(&source->lock);
    if (old.is_block) _Block_release(old.argument);
}
#define HANDLER(name, which)                                                                       \
    EXPORT void dispatch_source_set_##name(struct source *source, block_t block) {                 \
        set_handler(source, which, block ? call_block(block) : (struct call){0});                  \
    }                                                                                              \
    EXPORT void dispatch_source_set_##name##_f(struct source *source, function_t *function) {      \
        set_handler(source, which, (struct call){function, NULL, 0});                              \
    }
HANDLER(registration_handler, ON_REGISTRATION)
HANDLER(event_handler, ON_EVENT)
HANDLER(cancel_handler, ON_CANCEL)

EXPORT void dispatch_source_cancel(struct source *source) {
    acquire(&source->lock);
    source->is_cancelled = 1;
    kick(source);
    release(&source->lock);
}
EXPORT long dispatch_source_testcancel(struct source *source) { return source->is_cancelled; }
EXPORT uintptr_t dispatch_source_get_handle(struct source *source) { return source->handle; }
EXPORT unsigned long dispatch_source_get_mask(struct source *source) { return source->mask; }
EXPORT unsigned long dispatch_source_get_data(struct source *source) { return source->data; }
EXPORT void dispatch_source_merge_data(struct source *source, unsigned long data) {
    if (data) add_event(source, data);
}
// The leeway only allows a timer to be late.
EXPORT void dispatch_source_set_timer(struct source *source, uint64_t start, uint64_t interval,
                                      uint64_t leeway) {
    (void)leeway;
    acquire(&source->lock);
    source->pending = 0;
    source->has_event = 0;
    release(&source->lock);
    acquire(&manager.lock);
    source->when = start == TIME_NOW || start == WALL_TIME_NOW ? dispatch_time(start, 0) : start;
    source->interval = !interval ? 1 : interval > INT64_MAX ? TIME_FOREVER : interval;
    if (source->is_listed) wake_manager();
    release(&manager.lock);
}
