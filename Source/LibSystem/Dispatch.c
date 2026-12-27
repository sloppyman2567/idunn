// The part of Grand Central Dispatch that works without queues: semaphores,
// which Rust's threads wait with, and times.
#include "Thread.h"

// Times are nanoseconds of mach_absolute_time, or negative for the wall clock.
// Programs only pass them on, except for these.
#define TIME_NOW 0ull
#define WALL_TIME_NOW (~1ull)
#define TIME_FOREVER (~0ull)

uint64_t mach_absolute_time(void);

struct semaphore {
    uint32_t value;
    uint32_t waiting; // threads that may sleep until `value` changes
    uint32_t references;
};

static int is_wall_time(uint64_t time) { return time >> 63; }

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
    return add(when == TIME_NOW ? mach_absolute_time() : when, delta);
}
EXPORT uint64_t dispatch_walltime(const struct timespec *when, int64_t delta) {
    uint64_t start = when ? (uint64_t)when->tv_sec * 1000000000 + (uint64_t)when->tv_nsec
                          : wall_clock();
    return to_wall_time(add(start, delta));
}

// How long it is until then.
static uint64_t time_left(uint64_t when) {
    if (when == TIME_NOW) return 0;
    uint64_t now = is_wall_time(when) ? wall_clock() : mach_absolute_time();
    uint64_t end = is_wall_time(when) ? -when : when;
    return end > now ? end - now : 0;
}

EXPORT struct semaphore *dispatch_semaphore_create(long value) {
    if (value < 0) return NULL;
    struct semaphore *semaphore = malloc(sizeof *semaphore);
    if (semaphore) *semaphore = (struct semaphore){.value = (uint32_t)value, .references = 1};
    return semaphore;
}
// Semaphores are the only objects there are.
EXPORT void dispatch_retain(struct semaphore *semaphore) {
    __atomic_fetch_add(&semaphore->references, 1, __ATOMIC_RELAXED);
}
EXPORT void dispatch_release(struct semaphore *semaphore) {
    if (__atomic_fetch_sub(&semaphore->references, 1, __ATOMIC_ACQ_REL) == 1) free(semaphore);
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
