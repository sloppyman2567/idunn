// Clocks and sleeping. The counter of the guest's CPU is the host's monotonic
// clock in nanoseconds.
#include "LibSystem.h"

enum {
    CLOCK_MONOTONIC_RAW = 4,
    CLOCK_MONOTONIC_RAW_APPROX = 5,
    CLOCK_MONOTONIC = 6,
    CLOCK_UPTIME_RAW = 8,
    CLOCK_UPTIME_RAW_APPROX = 9,
    CLOCK_PROCESS_CPUTIME_ID = 12,
};
#define SECOND 1000000000

struct timeval {
    long tv_sec;
    int tv_usec;
};

EXPORT uint64_t mach_absolute_time(void) {
    uint64_t count;
    // The barrier keeps the read behind the code before it.
    __asm__ volatile("isb\n\tmrs %0, cntvct_el0" : "=r"(count));
    return count;
}
EXPORT uint64_t mach_approximate_time(void) { return mach_absolute_time(); }
EXPORT uint64_t mach_continuous_time(void) { return mach_absolute_time(); }

EXPORT int mach_timebase_info(uint32_t info[2]) {
    info[0] = info[1] = 1; // nanoseconds
    return 0;
}

// The time of all CPUs that the process used, in microseconds.
EXPORT long clock(void) {
    struct {
        struct timeval user, system;
        long others[14];
    } usage;
    if (getrusage(0, &usage)) return -1;
    return (usage.user.tv_sec + usage.system.tv_sec) * 1000000 + usage.user.tv_usec +
           usage.system.tv_usec;
}

EXPORT int clock_gettime(int number, struct timespec *time) {
    switch (number) {
    case CLOCK_REALTIME: {
        struct timeval now;
        if (gettimeofday(&now, NULL)) return -1;
        *time = (struct timespec){now.tv_sec, now.tv_usec * 1000L};
        return 0;
    }
    case CLOCK_MONOTONIC_RAW:
    case CLOCK_MONOTONIC_RAW_APPROX:
    case CLOCK_MONOTONIC:
    case CLOCK_UPTIME_RAW:
    case CLOCK_UPTIME_RAW_APPROX: {
        uint64_t now = mach_absolute_time();
        *time = (struct timespec){(long)(now / SECOND), (long)(now % SECOND)};
        return 0;
    }
    case CLOCK_PROCESS_CPUTIME_ID: {
        long microseconds = clock();
        *time = (struct timespec){microseconds / 1000000, microseconds % 1000000 * 1000};
        return 0;
    }
    default: errno = EINVAL; return -1;
    }
}

EXPORT uint64_t clock_gettime_nsec_np(int clock) {
    struct timespec time;
    if (clock_gettime(clock, &time)) return 0;
    return (uint64_t)time.tv_sec * SECOND + (uint64_t)time.tv_nsec;
}

EXPORT int clock_getres(int clock, struct timespec *resolution) {
    struct timespec time;
    if (clock_gettime(clock, &time)) return -1;
    if (resolution) *resolution = (struct timespec){0, clock == CLOCK_REALTIME ? 1000 : 1};
    return 0;
}

EXPORT int nanosleep(const struct timespec *time, struct timespec *rest) {
    if (time->tv_sec < 0 || time->tv_nsec < 0 || time->tv_nsec >= SECOND) {
        errno = EINVAL;
        return -1;
    }
    uint64_t start = mach_absolute_time();
    if (sleep_for(time->tv_sec, time->tv_nsec)) {
        if (rest) {
            uint64_t passed = mach_absolute_time() - start;
            uint64_t all = (uint64_t)time->tv_sec * SECOND + (uint64_t)time->tv_nsec;
            uint64_t left = all > passed ? all - passed : 0;
            *rest = (struct timespec){(long)(left / SECOND), (long)(left % SECOND)};
        }
        errno = EINTR;
        return -1;
    }
    if (rest) *rest = (struct timespec){0, 0};
    return 0;
}

EXPORT int usleep(unsigned microseconds) {
    struct timespec time = {microseconds / 1000000, microseconds % 1000000 * 1000L};
    return nanosleep(&time, NULL);
}

EXPORT unsigned sleep(unsigned seconds) {
    struct timespec time = {seconds, 0}, rest;
    if (nanosleep(&time, &rest) == 0) return 0;
    return (unsigned)rest.tv_sec + (rest.tv_nsec >= SECOND / 2);
}

EXPORT int mach_wait_until(uint64_t deadline) {
    uint64_t now = mach_absolute_time();
    if (deadline > now) {
        uint64_t rest = deadline - now;
        struct timespec time = {(long)(rest / SECOND), (long)(rest % SECOND)};
        nanosleep(&time, NULL);
    }
    return 0;
}
