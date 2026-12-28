// Grand Central Dispatch, with ARC and a run loop. Returns 42, or the line of the
// check that failed. With the argument "main" it ends in dispatch_main, and with
// "fork" it uses queues in the child of a fork.
#include "../Source/Frameworks/Foundation/Foundation.h"

typedef NSObject *object_t; // each dispatch object is one for ARC
typedef void (^block_t)(void);
object_t dispatch_queue_create(const char *label, object_t attribute) __attribute__((ns_returns_retained));
object_t dispatch_queue_create_with_target(const char *label, object_t attribute, object_t target)
    __asm__("_dispatch_queue_create_with_target$V2") __attribute__((ns_returns_retained));
object_t dispatch_queue_attr_make_initially_inactive(object_t attribute);
object_t dispatch_queue_attr_make_with_qos_class(object_t attribute, unsigned class, int priority);
object_t dispatch_get_global_queue(long identifier, unsigned long flags);
object_t dispatch_group_create(void) __attribute__((ns_returns_retained));
object_t dispatch_semaphore_create(long value) __attribute__((ns_returns_retained));
object_t dispatch_source_create(const void *type, uintptr_t handle, unsigned long mask, object_t queue)
    __attribute__((ns_returns_retained));
object_t dispatch_data_create(const void *bytes, size_t size, object_t queue, block_t destructor)
    __attribute__((ns_returns_retained));
object_t dispatch_data_create_concat(object_t first, object_t second) __attribute__((ns_returns_retained));
object_t dispatch_data_create_subrange(object_t data, size_t offset, size_t size) __attribute__((ns_returns_retained));
object_t dispatch_data_create_map(object_t data, const void **bytes, size_t *size) __attribute__((ns_returns_retained));
size_t dispatch_data_get_size(object_t data);
block_t dispatch_block_create(unsigned long flags, block_t block) __attribute__((ns_returns_retained));
long dispatch_block_wait(block_t block, uint64_t timeout), dispatch_block_testcancel(block_t block);
void dispatch_block_cancel(block_t block);
void dispatch_async(object_t queue, block_t block), dispatch_sync(object_t queue, block_t block);
void dispatch_barrier_async(object_t queue, block_t block), dispatch_barrier_sync(object_t queue, block_t block);
void dispatch_after(uint64_t when, object_t queue, block_t block);
void dispatch_apply(size_t count, object_t queue, void (^block)(size_t index));
void dispatch_once(long *once, block_t block);
void dispatch_suspend(object_t object), dispatch_resume(object_t object), dispatch_activate(object_t object);
void dispatch_group_enter(object_t group), dispatch_group_leave(object_t group);
void dispatch_group_async(object_t group, object_t queue, block_t block);
void dispatch_group_notify(object_t group, object_t queue, block_t block);
long dispatch_group_wait(object_t group, uint64_t timeout);
long dispatch_semaphore_wait(object_t semaphore, uint64_t timeout), dispatch_semaphore_signal(object_t semaphore);
void dispatch_source_set_event_handler(object_t source, block_t block);
void dispatch_source_set_cancel_handler(object_t source, block_t block);
void dispatch_source_set_timer(object_t source, uint64_t start, uint64_t interval, uint64_t leeway);
void dispatch_source_merge_data(object_t source, unsigned long data), dispatch_source_cancel(object_t source);
unsigned long dispatch_source_get_data(object_t source);
void dispatch_queue_set_specific(object_t queue, const void *key, void *value, void (*destroy)(void *));
void *dispatch_get_specific(const void *key);
const char *dispatch_queue_get_label(object_t queue);
void dispatch_assert_queue(object_t queue) __asm__("_dispatch_assert_queue$V2");
uint64_t dispatch_time(uint64_t when, int64_t delta), mach_absolute_time(void);
void *voucher_copy(void), *voucher_adopt(void *voucher), *os_retain(void *object);
void os_release(void *object);
unsigned qos_class_self(void);
__attribute__((noreturn)) void dispatch_main(void);
struct opaque;
extern struct opaque _dispatch_main_q, _dispatch_queue_attr_concurrent, _dispatch_data_empty;
extern struct opaque _dispatch_source_type_timer, _dispatch_source_type_read, _dispatch_source_type_data_add;
#define MAIN ((__bridge object_t)(void *)&_dispatch_main_q)
#define CONCURRENT ((__bridge object_t)(void *)&_dispatch_queue_attr_concurrent)
#define GLOBAL dispatch_get_global_queue(0, 0)
#define FOREVER (~0ull)
#define MILLISECONDS(count) ((count) * 1000000ll)
#define SOON dispatch_time(0, 20 * MILLISECONDS(1000))

int printf(const char *format, ...);
int strcmp(const char *left, const char *right);
int usleep(unsigned microseconds);
int pipe(int fds[2]), close(int fd), fork(void), waitpid(int process, int *status, int options);
long read(int fd, void *data, size_t size), write(int fd, const void *data, size_t size);
_Noreturn void exit(int status), _exit(int status);
void *pthread_self(void);
int pthread_main_np(void);

#define CHECK(...)                                                                                                     \
    if (!(__VA_ARGS__)) return __LINE__

static int alive;
@interface Counted : NSObject
@end
@implementation Counted
- (instancetype)init {
    __atomic_add_fetch(&alive, 1, __ATOMIC_SEQ_CST);
    return self;
}
- (void)dealloc {
    __atomic_sub_fetch(&alive, 1, __ATOMIC_SEQ_CST);
}
@end

static int check_queues(void) {
    object_t serial = dispatch_queue_create("serial", nil), wide = dispatch_queue_create("wide", CONCURRENT);
    __block int next = 0, wrong = 0, together = 0, most = 0;
    for (int i = 0; i < 2000; i++) {
        dispatch_async(serial, ^{
            if (next++ != i) wrong++;
        });
    }
    __block void *thread = NULL;
    dispatch_sync(serial, ^{ thread = pthread_self(); });
    CHECK(next == 2000 && !wrong && thread == pthread_self());

    // A barrier waits for what is before it, and all after it waits for the barrier.
    object_t meeting = dispatch_semaphore_create(0), group = dispatch_group_create();
    __block int before = 0, at_barrier = -1, after = 0;
    for (int i = 0; i < 2; i++) {
        dispatch_group_async(group, wide, ^{
            // Two at the same time, or this never ends.
            dispatch_semaphore_signal(meeting);
            usleep(2000);
            __atomic_add_fetch(&before, 1, __ATOMIC_SEQ_CST);
        });
    }
    CHECK(!dispatch_semaphore_wait(meeting, SOON) && !dispatch_semaphore_wait(meeting, SOON));
    dispatch_barrier_async(wide, ^{ at_barrier = before * 10 + after; });
    for (int i = 0; i < 3; i++) dispatch_group_async(group, wide, ^{ __atomic_add_fetch(&after, 1, __ATOMIC_SEQ_CST); });
    CHECK(!dispatch_group_wait(group, SOON) && at_barrier == 20 && after == 3);
    dispatch_barrier_sync(wide, ^{ after = 9; });
    CHECK(after == 9);

    // Many threads that all want the same queue at once.
    __block int plain = 0;
    dispatch_apply(1000, GLOBAL, ^(size_t index) { dispatch_sync(serial, ^{ plain++; }); });
    CHECK(plain == 1000);

    // Two serial queues that share a target never run together.
    object_t shared = dispatch_queue_create("shared", nil);
    object_t left = dispatch_queue_create_with_target("left", nil, shared);
    object_t right = dispatch_queue_create_with_target("right", CONCURRENT, shared);
    for (int i = 0; i < 400; i++) {
        dispatch_group_async(group, i % 2 ? left : right, ^{
            int now = __atomic_add_fetch(&together, 1, __ATOMIC_SEQ_CST);
            if (now > most) most = now;
            __atomic_sub_fetch(&together, 1, __ATOMIC_SEQ_CST);
        });
        if (i % 50 == 0) dispatch_sync(left, ^{ if (together) most = 100; });
    }
    CHECK(!dispatch_group_wait(group, SOON) && most == 1);
    static int key;
    dispatch_queue_set_specific(shared, &key, &key, NULL);
    __block BOOL knows = NO;
    dispatch_sync(left, ^{
        dispatch_assert_queue(shared);
        knows = dispatch_get_specific(&key) == &key && !strcmp(dispatch_queue_get_label(nil), "left");
    });
    CHECK(knows && !dispatch_get_specific(&key));

    object_t inactive = dispatch_queue_create("inactive", dispatch_queue_attr_make_initially_inactive(nil));
    __block int ran = 0;
    dispatch_async(inactive, ^{ ran++; });
    usleep(3000);
    CHECK(ran == 0);
    dispatch_activate(inactive);
    dispatch_sync(inactive, ^{ ran++; });
    dispatch_suspend(inactive);
    dispatch_async(inactive, ^{ ran++; });
    usleep(3000);
    CHECK(ran == 2);
    dispatch_resume(inactive);
    dispatch_sync(inactive, ^{});
    CHECK(ran == 3);
    return 0;
}

static int check_groups(void) {
    object_t group = dispatch_group_create(), done = dispatch_semaphore_create(0);
    __block int count = 0;
    dispatch_group_enter(group);
    dispatch_group_notify(group, GLOBAL, ^{
        count++;
        dispatch_semaphore_signal(done);
    });
    CHECK(dispatch_group_wait(group, dispatch_time(0, MILLISECONDS(5))) != 0 && count == 0);
    dispatch_group_leave(group);
    CHECK(!dispatch_semaphore_wait(done, SOON) && count == 1 && !dispatch_group_wait(group, 0));

    // More work that waits than there are processors. The last one lets all go.
    object_t gate = dispatch_semaphore_create(0);
    for (int i = 0; i < 40; i++) {
        dispatch_group_async(group, GLOBAL, ^{
            dispatch_semaphore_wait(gate, FOREVER);
            dispatch_semaphore_signal(gate);
        });
    }
    dispatch_group_async(group, GLOBAL, ^{ dispatch_semaphore_signal(gate); });
    CHECK(!dispatch_group_wait(group, SOON));

    static long once;
    dispatch_apply(8, GLOBAL, ^(size_t index) {
        dispatch_once(&once, ^{
            usleep(1000);
            count = 5;
        });
        if (count != 5) alive = 1000;
    });
    CHECK(count == 5 && alive < 1000 && once == -1);

    block_t work = dispatch_block_create(0, ^{ count++; });
    CHECK(dispatch_block_wait(work, 0));
    dispatch_async(GLOBAL, work);
    CHECK(!dispatch_block_wait(work, SOON) && count == 6);
    block_t cancelled = dispatch_block_create(0, ^{ count++; });
    dispatch_block_cancel(cancelled);
    cancelled();
    CHECK(count == 6 && dispatch_block_testcancel(cancelled));
    return 0;
}

static int check_objects(void) {
    @autoreleasepool {
        object_t queue = dispatch_queue_create("kept", nil);
        CHECK([queue isKindOfClass:[NSObject class]] && [[queue description] length]);
        NSMutableArray *list = [NSMutableArray arrayWithObjects:queue, dispatch_group_create(), nil];
        Counted *counted = [Counted new];
        for (int i = 0; i < 100; i++) {
            dispatch_async(queue, ^{
                (void)counted;
                // Goes with the pool of this call.
                (void)[NSString stringWithFormat:@"%d %@", i, [Counted new]];
            });
        }
        dispatch_after(dispatch_time(0, MILLISECONDS(2)), queue, ^{ (void)counted; });
        [list removeAllObjects];
        __weak object_t weak = queue;
        CHECK(weak == queue);
    }
    // The queue lives until its work is over, and then nothing is left.
    for (int i = 0; i < 2000 && __atomic_load_n(&alive, __ATOMIC_SEQ_CST); i++) usleep(1000);
    CHECK(alive == 0);

    __block int freed = 0;
    object_t end = dispatch_semaphore_create(0);
    @autoreleasepool {
        object_t first = dispatch_data_create("hello ", 6, nil, nil);
        object_t second = dispatch_data_create("world!", 6, GLOBAL, ^{
            freed++;
            dispatch_semaphore_signal(end);
        });
        object_t part = dispatch_data_create_subrange(dispatch_data_create_concat(first, second), 4, 4);
        const void *bytes;
        size_t size;
        object_t map = dispatch_data_create_map(part, &bytes, &size);
        CHECK(map && size == 4 && !strcmp([[NSString alloc] initWithBytes:bytes length:4 encoding:4].UTF8String, "o wo"));
        CHECK(dispatch_data_get_size((__bridge object_t)(void *)&_dispatch_data_empty) == 0);
    }
    CHECK(!dispatch_semaphore_wait(end, SOON) && freed == 1);
    return 0;
}

static int check_sources(void) {
    object_t queue = dispatch_queue_create("events", nil), end = dispatch_semaphore_create(0);
    object_t timer = dispatch_source_create(&_dispatch_source_type_timer, 0, 0, queue);
    __block unsigned long ticks = 0;
    __block int cancelled = 0;
    NSDate *start = [NSDate date];
    dispatch_source_set_timer(timer, dispatch_time(0, MILLISECONDS(10)), MILLISECONDS(5), 0);
    dispatch_source_set_event_handler(timer, ^{
        ticks += dispatch_source_get_data(timer);
        if (ticks >= 5) dispatch_source_cancel(timer);
    });
    dispatch_source_set_cancel_handler(timer, ^{
        cancelled++;
        dispatch_semaphore_signal(end);
    });
    dispatch_resume(timer);
    CHECK(!dispatch_semaphore_wait(end, SOON) && ticks >= 5 && cancelled == 1 && -start.timeIntervalSinceNow >= 0.03);

    int fds[2];
    CHECK(!pipe(fds));
    int input = fds[0];
    object_t reader = dispatch_source_create(&_dispatch_source_type_read, (uintptr_t)input, 0, queue);
    __block int bytes = 0;
    dispatch_source_set_event_handler(reader, ^{
        char text[4];
        long size = read(input, text, sizeof text);
        if (size > 0) bytes += size;
        // The end of the file is a call without any bytes.
        if (size == 0 && dispatch_source_get_data(reader) == 0) dispatch_source_cancel(reader);
    });
    dispatch_source_set_cancel_handler(reader, ^{
        close(input);
        dispatch_semaphore_signal(end);
    });
    dispatch_activate(reader);
    CHECK(write(fds[1], "0123456789", 10) == 10);
    usleep(2000);
    CHECK(write(fds[1], "abc", 3) == 3 && !close(fds[1]));
    CHECK(!dispatch_semaphore_wait(end, SOON) && bytes == 13);

    object_t adder = dispatch_source_create(&_dispatch_source_type_data_add, 0, 0, queue);
    __block unsigned long sum = 0;
    dispatch_source_set_event_handler(adder, ^{
        sum += dispatch_source_get_data(adder);
        if (sum == 100) dispatch_semaphore_signal(end);
    });
    dispatch_resume(adder);
    dispatch_apply(100, GLOBAL, ^(size_t index) { dispatch_source_merge_data(adder, 1); });
    CHECK(!dispatch_semaphore_wait(end, SOON));
    dispatch_source_cancel(adder);

    __block int order = 0;
    dispatch_after(dispatch_time(0, MILLISECONDS(15)), queue, ^{
        order = order * 10 + 2;
        dispatch_semaphore_signal(end);
    });
    dispatch_after(dispatch_time(0, MILLISECONDS(4)), queue, ^{ order = order * 10 + 1; });
    dispatch_after(FOREVER, queue, ^{ order = 0; });
    CHECK(!dispatch_semaphore_wait(end, SOON) && order == 12);

    // Bit 63 alone is the clock that goes on while the computer sleeps (libdispatch shims/time.h).
    const uint64_t continuous = 1ull << 63;
    uint64_t later = dispatch_time(continuous, MILLISECONDS(10));
    CHECK(later >> 62 == 2 && dispatch_time(later, 5) == later + 5 && dispatch_time(continuous, INT64_MAX) == FOREVER);
    CHECK(later - continuous - mach_absolute_time() <= MILLISECONDS(10));
    CHECK(dispatch_semaphore_wait(end, later) != 0 && mach_absolute_time() >= later - continuous);
    CHECK(dispatch_semaphore_wait(end, continuous) != 0);
    dispatch_after(dispatch_time(continuous, MILLISECONDS(5)), queue, ^{ dispatch_semaphore_signal(end); });
    CHECK(!dispatch_semaphore_wait(end, SOON) && order == 12);
    return 0;
}

// What Swift's concurrency calls. A job leads to a table like DispatchClassMetadata in
// swift/ABI/Metadata.h.
struct job {
    const struct job_table {
        void *others[5];
        unsigned long type;
        void (*run)(struct job *job, void *queue, unsigned flags);
    } *kind;
    int runs;
    void *end;
};
void dispatch_async_swift_job(object_t queue, struct job *job, unsigned class);
static void run_job(struct job *job, void *queue, unsigned flags) {
    job->runs++;
    dispatch_semaphore_signal((__bridge object_t)job->end);
}
struct recursive_lock {
    unsigned word, depth;
};
void os_unfair_recursive_lock_lock_with_options(struct recursive_lock *lock, unsigned options);
void os_unfair_recursive_lock_unlock(struct recursive_lock *lock);
static struct recursive_lock recursive;

static int check_swift(void) {
    static const struct job_table table = {.run = run_job};
    object_t end = dispatch_semaphore_create(0);
    struct job job = {&table, 0, (__bridge void *)end};
    dispatch_async_swift_job(GLOBAL, &job, 0x15);
    CHECK(!dispatch_semaphore_wait(end, SOON) && job.runs == 1);
    CHECK(!voucher_copy() && !voucher_adopt(NULL) && qos_class_self());
    void *object = (__bridge void *)end;
    CHECK(os_retain(object) == object && !os_retain(NULL));
    os_release(object);
    os_release(NULL);

    __block int count = 0;
    dispatch_apply(64, GLOBAL, ^(size_t index) {
        for (int i = 0; i < 500; i++) {
            for (int depth = 0; depth < 3; depth++) os_unfair_recursive_lock_lock_with_options(&recursive, 0);
            count++;
            if (i % 100 == 0) usleep(10);
            for (int depth = 0; depth < 3; depth++) os_unfair_recursive_lock_unlock(&recursive);
        }
    });
    CHECK(count == 32000 && !recursive.word && !recursive.depth);
    return 0;
}

static int check_main(void) {
    __block int count = 0, wrong = 0;
    __block BOOL is_over = NO;
    dispatch_async(MAIN, ^{ count++; });
    dispatch_async(GLOBAL, ^{
        for (int i = 0; i < 50; i++) {
            dispatch_sync(MAIN, ^{
                if (!pthread_main_np() || count++ != i + 1) wrong++;
            });
        }
        dispatch_after(dispatch_time(0, MILLISECONDS(5)), MAIN, ^{ is_over = YES; });
    });
    NSDate *limit = [NSDate dateWithTimeIntervalSinceNow:20];
    while (!is_over && limit.timeIntervalSinceNow > 0) [[NSRunLoop mainRunLoop] runMode:NSDefaultRunLoopMode beforeDate:limit];
    CHECK(is_over && count == 51 && !wrong);

    // The main queue is serial, so a run loop inside of its work leaves it alone.
    __block int inner = 0, seen = -1;
    dispatch_async(MAIN, ^{
        [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
        seen = inner;
    });
    dispatch_async(MAIN, ^{ inner = 1; });
    while (!inner && limit.timeIntervalSinceNow > 0) [[NSRunLoop mainRunLoop] runMode:NSDefaultRunLoopMode beforeDate:limit];
    CHECK(inner == 1 && seen == 0);
    return 0;
}

int main(int count, char **arguments) {
    int line = check_queues();
    if (!line) line = check_groups();
    if (!line) line = check_objects();
    if (!line) line = check_swift();
    if (!line) line = check_sources();
    if (count > 1 && !strcmp(arguments[1], "fork") && !line) {
        int process = fork();
        if (!process) _exit(check_queues() || check_sources() ? 1 : 0);
        int status = -1;
        if (waitpid(process, &status, 0) != process || status) line = __LINE__;
    }
    if (count > 1 && !strcmp(arguments[1], "main") && !line) {
        dispatch_async(GLOBAL, ^{ dispatch_async(MAIN, ^{ exit(pthread_main_np() ? 42 : 1); }); });
        dispatch_main();
    }
    if (!line) line = check_main();
    if (line) printf("line %d failed\n", line);
    return line ? 1 : 42;
}
