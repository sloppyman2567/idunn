// Mach semaphores. The kernel has them on macOS; here they are memory of the
// program, and a thread that has to wait uses the same calls as a lock. Results
// follow xnu's sync_sema.c, but a signal does not end a wait with KERN_ABORTED.
#include "Thread.h"

enum {
    KERN_SUCCESS = 0,
    KERN_INVALID_ARGUMENT = 4,
    KERN_RESOURCE_SHORTAGE = 6,
    KERN_INVALID_NAME = 15,
    KERN_INVALID_RIGHT = 17,
    KERN_INVALID_VALUE = 18,
    KERN_TERMINATED = 37,
    KERN_OPERATION_TIMED_OUT = 49,
};
enum { KNOWN_POLICIES = 6 }; // SYNC_POLICY_USER_MASK; the order of threads is not kept

uint64_t clock_gettime_nsec_np(int clock);
enum { CLOCK_UPTIME_RAW = 8 };

// A name has a bit that no other port has, the place in the table, and a number
// that changes when the place is used again.
enum { NAME = 0x40000000, USES = 0x100, BLOCK_SIZE = 256, BLOCK_COUNT = 256 };

struct semaphore {
    uint32_t value;
    uint32_t name;  // 0 without a semaphore
    uint32_t users; // threads in a call about it; the place is not used again meanwhile
    uint32_t uses;
};
static struct semaphore *blocks[BLOCK_COUNT]; // never freed
static struct lock table_lock;

static struct semaphore *leave_semaphore(struct semaphore *semaphore) {
    __atomic_fetch_sub(&semaphore->users, 1, __ATOMIC_SEQ_CST);
    return NULL;
}
static int is_there(struct semaphore *semaphore, uint32_t name) {
    return __atomic_load_n(&semaphore->name, __ATOMIC_SEQ_CST) == name;
}
// Finds a semaphore and counts the thread as a user, or returns an error.
static int enter_semaphore(uint32_t name, struct semaphore **result) {
    uint32_t place = (name & ~(uint32_t)NAME) / USES;
    if (!(name & NAME) || place >= BLOCK_COUNT * BLOCK_SIZE) return KERN_INVALID_NAME;
    struct semaphore *block = __atomic_load_n(&blocks[place / BLOCK_SIZE], __ATOMIC_ACQUIRE);
    if (!block) return KERN_INVALID_NAME;
    struct semaphore *semaphore = &block[place % BLOCK_SIZE];
    __atomic_fetch_add(&semaphore->users, 1, __ATOMIC_SEQ_CST);
    if (!is_there(semaphore, name)) {
        leave_semaphore(semaphore);
        return KERN_INVALID_RIGHT; // a dead name
    }
    *result = semaphore;
    return KERN_SUCCESS;
}

EXPORT int semaphore_create(unsigned task, unsigned *name, int policy, int value) {
    *name = 0;
    if (!task || value < 0 || policy & ~KNOWN_POLICIES) return KERN_INVALID_ARGUMENT;
    int result = KERN_RESOURCE_SHORTAGE;
    acquire(&table_lock);
    for (uint32_t place = 0; place < BLOCK_COUNT * BLOCK_SIZE; place++) {
        struct semaphore **block = &blocks[place / BLOCK_SIZE];
        if (!*block) {
            struct semaphore *fresh = calloc(BLOCK_SIZE, sizeof *fresh);
            if (!fresh) break;
            __atomic_store_n(block, fresh, __ATOMIC_RELEASE);
        }
        struct semaphore *semaphore = &(*block)[place % BLOCK_SIZE];
        if (semaphore->name || __atomic_load_n(&semaphore->users, __ATOMIC_SEQ_CST)) continue;
        __atomic_store_n(&semaphore->value, (uint32_t)value, __ATOMIC_SEQ_CST);
        *name = NAME | place * USES | semaphore->uses++ % USES;
        __atomic_store_n(&semaphore->name, *name, __ATOMIC_SEQ_CST);
        result = KERN_SUCCESS;
        break;
    }
    release(&table_lock);
    return result;
}

EXPORT int semaphore_destroy(unsigned task, unsigned name) {
    struct semaphore *semaphore;
    if (!task || enter_semaphore(name, &semaphore)) return KERN_INVALID_ARGUMENT;
    uint32_t own = name;
    int is_first = __atomic_compare_exchange_n(&semaphore->name, &own, 0, 0, __ATOMIC_SEQ_CST, __ATOMIC_SEQ_CST);
    // A thread that waits sees another value, and then that the name is gone.
    __atomic_fetch_add(&semaphore->value, 1, __ATOMIC_SEQ_CST);
    wake_all(&semaphore->value);
    leave_semaphore(semaphore);
    return is_first ? KERN_SUCCESS : KERN_INVALID_ARGUMENT;
}

EXPORT int semaphore_signal(unsigned name) {
    struct semaphore *semaphore;
    int result = enter_semaphore(name, &semaphore);
    if (result) return result;
    __atomic_fetch_add(&semaphore->value, 1, __ATOMIC_SEQ_CST);
    // There is nobody to wake if this thread is the only user.
    if (__atomic_load_n(&semaphore->users, __ATOMIC_SEQ_CST) > 1) wake_one(&semaphore->value);
    leave_semaphore(semaphore);
    return KERN_SUCCESS;
}

static int wait_for(unsigned name, const uint64_t *nanoseconds) {
    struct semaphore *semaphore;
    int result = enter_semaphore(name, &semaphore);
    if (result) return result;
    uint64_t end = nanoseconds ? clock_gettime_nsec_np(CLOCK_UPTIME_RAW) + *nanoseconds : 0;
    for (;;) {
        if (!is_there(semaphore, name)) {
            result = KERN_TERMINATED;
            break;
        }
        uint32_t value = __atomic_load_n(&semaphore->value, __ATOMIC_SEQ_CST);
        if (value) {
            if (__atomic_compare_exchange_n(&semaphore->value, &value, value - 1, 0, __ATOMIC_SEQ_CST, __ATOMIC_SEQ_CST)) break;
            continue;
        }
        uint64_t left = 0;
        if (nanoseconds) {
            uint64_t now = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
            if (now >= end) {
                result = KERN_OPERATION_TIMED_OUT;
                break;
            }
            left = end - now;
        }
        wait_on(&semaphore->value, 0, nanoseconds ? &left : NULL);
    }
    leave_semaphore(semaphore);
    return result;
}
EXPORT int semaphore_wait(unsigned name) { return wait_for(name, NULL); }

struct mach_timespec {
    unsigned seconds;
    int nanoseconds;
};
EXPORT int semaphore_timedwait(unsigned name, struct mach_timespec time) {
    if (time.nanoseconds < 0 || time.nanoseconds >= 1000000000) return KERN_INVALID_VALUE;
    uint64_t all = time.seconds * 1000000000ull + (uint64_t)time.nanoseconds;
    return wait_for(name, &all);
}
