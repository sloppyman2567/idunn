// Mutexes, conditions, read-write locks and os_unfair_lock, on the kernel's
// ulock calls. A lock that nobody waits for needs no system call.
#include "Thread.h"

enum { FREE = 0, HELD = 1, CONTENDED = 2 }; // CONTENDED: someone may wait
#define SPINS 100

static int try_acquire_word(uint32_t *word) {
    uint32_t expected = FREE;
    return __atomic_compare_exchange_n(word, &expected, HELD, 0, __ATOMIC_ACQUIRE,
                                       __ATOMIC_RELAXED);
}

static void acquire_word(uint32_t *word) {
    for (int i = 0; i < SPINS; i++) {
        if (__atomic_load_n(word, __ATOMIC_RELAXED) == FREE && try_acquire_word(word)) return;
        __asm__ volatile("yield");
    }
    // Who gets the lock after waiting cannot know if others wait too.
    while (__atomic_exchange_n(word, CONTENDED, __ATOMIC_ACQUIRE) != FREE) {
        wait_on(word, CONTENDED, NULL);
    }
}

static void release_word(uint32_t *word) {
    if (__atomic_exchange_n(word, FREE, __ATOMIC_RELEASE) == CONTENDED) wake_one(word);
}

void acquire(struct lock *lock) { acquire_word(&lock->word); }
void release(struct lock *lock) { release_word(&lock->word); }

EXPORT void os_unfair_lock_lock(struct lock *lock) { acquire(lock); }
EXPORT void os_unfair_lock_unlock(struct lock *lock) { release(lock); }
EXPORT _Bool os_unfair_lock_trylock(struct lock *lock) {
    return try_acquire_word(&lock->word) != 0;
}

// One thread can take this one several times. Its first word is the port of the thread that has it
// (libplatform os/lock.c), here with a bit for others that wait.
struct recursive_lock {
    uint32_t word, depth;
};
#define SOMEONE_WAITS (1u << 31)
EXPORT void os_unfair_recursive_lock_lock_with_options(struct recursive_lock *lock, unsigned options) {
    (void)options;
    uint32_t self = current_thread()->port, old = FREE, new = self;
    for (;;) {
        if ((old & ~SOMEONE_WAITS) == self) {
            lock->depth++;
            return;
        }
        if (__atomic_compare_exchange_n(&lock->word, &old, old ? old | SOMEONE_WAITS : new, 0,
                                        __ATOMIC_ACQUIRE, __ATOMIC_RELAXED)) {
            if (!old) return;
            wait_on(&lock->word, old | SOMEONE_WAITS, NULL);
            // Others may still wait after this one gets it.
            new = self | SOMEONE_WAITS;
            old = FREE;
        }
    }
}
EXPORT void os_unfair_recursive_lock_unlock(struct recursive_lock *lock) {
    if (lock->depth) {
        lock->depth--;
    } else if (__atomic_exchange_n(&lock->word, FREE, __ATOMIC_RELEASE) & SOMEONE_WAITS) {
        wake_one(&lock->word);
    }
}

// Mutexes. The static initializers of the macOS headers differ only in the
// signature, which says the kind.

enum {
    SIGNATURE_NORMAL = 0x32AAABA7,
    SIGNATURE_ERRORCHECK = 0x32AAABA1,
    SIGNATURE_RECURSIVE = 0x32AAABA2,
    SIGNATURE_FIRST_FIT = 0x32AAABA3,
    MUTEX_NORMAL = 0,
    MUTEX_ERRORCHECK = 1,
    MUTEX_RECURSIVE = 2,
    ATTRIBUTE_SIGNATURE = 0x4D545841,
};

typedef struct {
    long signature;
    uint32_t word;
    uint32_t depth; // of a recursive mutex
    struct thread *owner; // not for a normal mutex
} pthread_mutex_t;
_Static_assert(sizeof(pthread_mutex_t) <= 64, "larger than _opaque_pthread_mutex_t");

typedef struct {
    long signature;
    uint8_t type, protocol, policy, shared;
} pthread_mutexattr_t;

EXPORT int pthread_mutex_init(pthread_mutex_t *mutex, const pthread_mutexattr_t *attributes) {
    int type = attributes ? attributes->type : MUTEX_NORMAL;
    *mutex = (pthread_mutex_t){.signature = type == MUTEX_RECURSIVE    ? SIGNATURE_RECURSIVE
                                            : type == MUTEX_ERRORCHECK ? SIGNATURE_ERRORCHECK
                                                                       : SIGNATURE_NORMAL};
    return 0;
}

EXPORT int pthread_mutex_destroy(pthread_mutex_t *mutex) {
    if (__atomic_load_n(&mutex->word, __ATOMIC_RELAXED) != FREE) return EBUSY;
    mutex->signature = 0;
    return 0;
}

// Handles what needs to know the owner. Returns -1 if the lock has to be
// taken.
static int check_owner(pthread_mutex_t *mutex, int trying) {
    switch (mutex->signature) {
    case SIGNATURE_NORMAL:
    case SIGNATURE_FIRST_FIT: return -1;
    case SIGNATURE_RECURSIVE:
    case SIGNATURE_ERRORCHECK: break;
    default: return EINVAL;
    }
    if (__atomic_load_n(&mutex->owner, __ATOMIC_RELAXED) != current_thread()) return -1;
    if (mutex->signature == SIGNATURE_ERRORCHECK) return trying ? EBUSY : EDEADLK;
    if (mutex->depth == UINT32_MAX) return EAGAIN;
    mutex->depth++;
    return 0;
}

static void set_owner(pthread_mutex_t *mutex) {
    if (mutex->signature == SIGNATURE_NORMAL || mutex->signature == SIGNATURE_FIRST_FIT) return;
    __atomic_store_n(&mutex->owner, current_thread(), __ATOMIC_RELAXED);
}

EXPORT int pthread_mutex_lock(pthread_mutex_t *mutex) {
    int result = check_owner(mutex, 0);
    if (result >= 0) return result;
    if (!try_acquire_word(&mutex->word)) acquire_word(&mutex->word);
    set_owner(mutex);
    return 0;
}

EXPORT int pthread_mutex_trylock(pthread_mutex_t *mutex) {
    int result = check_owner(mutex, 1);
    if (result >= 0) return result;
    if (!try_acquire_word(&mutex->word)) return EBUSY;
    set_owner(mutex);
    return 0;
}

EXPORT int pthread_mutex_unlock(pthread_mutex_t *mutex) {
    switch (mutex->signature) {
    case SIGNATURE_NORMAL:
    case SIGNATURE_FIRST_FIT: break;
    case SIGNATURE_RECURSIVE:
    case SIGNATURE_ERRORCHECK:
        if (__atomic_load_n(&mutex->owner, __ATOMIC_RELAXED) != current_thread()) return EPERM;
        if (mutex->depth) {
            mutex->depth--;
            return 0;
        }
        __atomic_store_n(&mutex->owner, NULL, __ATOMIC_RELAXED);
        break;
    default: return EINVAL;
    }
    release_word(&mutex->word);
    return 0;
}

EXPORT int pthread_mutexattr_init(pthread_mutexattr_t *attributes) {
    *attributes = (pthread_mutexattr_t){.signature = ATTRIBUTE_SIGNATURE, .policy = 1, .shared = 2};
    return 0;
}
EXPORT int pthread_mutexattr_destroy(pthread_mutexattr_t *attributes) {
    attributes->signature = 0;
    return 0;
}
EXPORT int pthread_mutexattr_settype(pthread_mutexattr_t *attributes, int type) {
    if (type < MUTEX_NORMAL || type > MUTEX_RECURSIVE) return EINVAL;
    attributes->type = (uint8_t)type;
    return 0;
}
EXPORT int pthread_mutexattr_gettype(const pthread_mutexattr_t *attributes, int *type) {
    *type = attributes->type;
    return 0;
}
// These are only remembered. There is one process, so shared or not is the
// same.
#define REMEMBER(field, name)                                                                      \
    EXPORT int pthread_mutexattr_set##name(pthread_mutexattr_t *attributes, int value) {           \
        attributes->field = (uint8_t)value;                                                        \
        return 0;                                                                                  \
    }                                                                                              \
    EXPORT int pthread_mutexattr_get##name(const pthread_mutexattr_t *attributes, int *value) {    \
        *value = attributes->field;                                                                \
        return 0;                                                                                  \
    }
REMEMBER(protocol, protocol)
REMEMBER(policy, policy_np)
REMEMBER(shared, pshared)

// Conditions. A waiter remembers the count of signals before it lets go of
// the mutex, and the kernel lets it sleep only if none came since.

enum { CONDITION_SIGNATURE = 0x3CB0B1BB };

typedef struct {
    long signature;
    uint32_t signals;
    uint32_t waiters;
} pthread_cond_t;
_Static_assert(sizeof(pthread_cond_t) <= 48, "larger than _opaque_pthread_cond_t");

EXPORT int pthread_cond_init(pthread_cond_t *condition, const void *attributes) {
    (void)attributes;
    *condition = (pthread_cond_t){.signature = CONDITION_SIGNATURE};
    return 0;
}
EXPORT int pthread_cond_destroy(pthread_cond_t *condition) {
    // A program may destroy a condition right after a broadcast. The threads
    // that it woke still use the condition for a moment, so give them time.
    for (int i = 0; __atomic_load_n(&condition->waiters, __ATOMIC_SEQ_CST); i++) {
        if (i == 1000) return EBUSY;
        sleep_for(0, i < 10 ? 1000 : 1000000);
    }
    condition->signature = 0;
    return 0;
}

static int wait_for_signal(pthread_cond_t *condition, pthread_mutex_t *mutex,
                           const uint64_t *nanoseconds) {
    if (condition->signature != CONDITION_SIGNATURE) return EINVAL;
    __atomic_add_fetch(&condition->waiters, 1, __ATOMIC_SEQ_CST);
    uint32_t signals = __atomic_load_n(&condition->signals, __ATOMIC_SEQ_CST);
    // A recursive mutex that is held twice stays held, as on macOS.
    int result = pthread_mutex_unlock(mutex);
    if (!result) {
        result = wait_on(&condition->signals, signals, nanoseconds);
    }
    // Before taking the mutex, because pthread_cond_destroy waits for this and
    // its caller may hold the mutex.
    __atomic_sub_fetch(&condition->waiters, 1, __ATOMIC_SEQ_CST);
    if (result != EPERM && result != EINVAL) pthread_mutex_lock(mutex);
    return result;
}

EXPORT int pthread_cond_wait(pthread_cond_t *condition, pthread_mutex_t *mutex) {
    return wait_for_signal(condition, mutex, NULL);
}

EXPORT int pthread_cond_timedwait_relative_np(pthread_cond_t *condition, pthread_mutex_t *mutex,
                                              const struct timespec *time) {
    if (time->tv_nsec < 0 || time->tv_nsec >= 1000000000) return EINVAL;
    uint64_t nanoseconds = 0;
    if (time->tv_sec >= 0) {
        // More than 100 years is as good as forever.
        uint64_t seconds = time->tv_sec < 4000000000 ? (uint64_t)time->tv_sec : 4000000000;
        nanoseconds = seconds * 1000000000 + (uint64_t)time->tv_nsec;
    }
    return wait_for_signal(condition, mutex, &nanoseconds);
}

EXPORT int pthread_cond_timedwait(pthread_cond_t *condition, pthread_mutex_t *mutex,
                                  const struct timespec *until) {
    if (until->tv_nsec < 0 || until->tv_nsec >= 1000000000) return EINVAL;
    struct timespec now;
    clock_gettime(CLOCK_REALTIME, &now);
    struct timespec rest = {until->tv_sec - now.tv_sec, until->tv_nsec - now.tv_nsec};
    if (rest.tv_nsec < 0) {
        rest.tv_nsec += 1000000000;
        rest.tv_sec--;
    }
    return pthread_cond_timedwait_relative_np(condition, mutex, &rest);
}

EXPORT int pthread_cond_signal(pthread_cond_t *condition) {
    if (condition->signature != CONDITION_SIGNATURE) return EINVAL;
    __atomic_add_fetch(&condition->signals, 1, __ATOMIC_SEQ_CST);
    if (__atomic_load_n(&condition->waiters, __ATOMIC_SEQ_CST)) wake_one(&condition->signals);
    return 0;
}

EXPORT int pthread_cond_broadcast(pthread_cond_t *condition) {
    if (condition->signature != CONDITION_SIGNATURE) return EINVAL;
    __atomic_add_fetch(&condition->signals, 1, __ATOMIC_SEQ_CST);
    if (__atomic_load_n(&condition->waiters, __ATOMIC_SEQ_CST)) wake_all(&condition->signals);
    return 0;
}

EXPORT int pthread_condattr_init(long attributes[2]) {
    attributes[0] = 0x434E4441;
    attributes[1] = 2;
    return 0;
}
EXPORT int pthread_condattr_destroy(long attributes[2]) {
    attributes[0] = 0;
    return 0;
}
EXPORT int pthread_condattr_setpshared(long attributes[2], int shared) {
    attributes[1] = shared;
    return 0;
}
EXPORT int pthread_condattr_getpshared(const long attributes[2], int *shared) {
    *shared = (int)attributes[1];
    return 0;
}

// Read-write locks. Writers go first, as on macOS.

enum { RWLOCK_SIGNATURE = 0x2DA8B3B4 };

typedef struct {
    long signature;
    struct lock lock; // for the fields below
    uint32_t turns;   // counts releases; waiters sleep on it
    uint32_t readers, waiting_writers, waiting;
    struct thread *writer;
} pthread_rwlock_t;
_Static_assert(sizeof(pthread_rwlock_t) <= 200, "larger than _opaque_pthread_rwlock_t");

EXPORT int pthread_rwlock_init(pthread_rwlock_t *lock, const void *attributes) {
    (void)attributes;
    *lock = (pthread_rwlock_t){.signature = RWLOCK_SIGNATURE};
    return 0;
}
EXPORT int pthread_rwlock_destroy(pthread_rwlock_t *lock) {
    if (lock->readers || lock->writer) return EBUSY;
    lock->signature = 0;
    return 0;
}

static void wait_for_turn(pthread_rwlock_t *lock) {
    uint32_t turns = lock->turns;
    lock->waiting++;
    release(&lock->lock);
    wait_on(&lock->turns, turns, NULL);
    acquire(&lock->lock);
    lock->waiting--;
}

static int lock_shared(pthread_rwlock_t *lock, int trying) {
    if (lock->signature != RWLOCK_SIGNATURE) return EINVAL;
    int result = 0;
    acquire(&lock->lock);
    while (lock->writer || lock->waiting_writers) {
        if (lock->writer == current_thread()) {
            result = trying ? EBUSY : EDEADLK;
        } else if (trying) {
            result = EBUSY;
        }
        if (result) break;
        wait_for_turn(lock);
    }
    if (!result) lock->readers++;
    release(&lock->lock);
    return result;
}

static int lock_exclusive(pthread_rwlock_t *lock, int trying) {
    if (lock->signature != RWLOCK_SIGNATURE) return EINVAL;
    int result = 0;
    acquire(&lock->lock);
    while (lock->writer || lock->readers) {
        if (trying) result = EBUSY;
        else if (lock->writer == current_thread()) result = EDEADLK;
        if (result) break;
        lock->waiting_writers++;
        wait_for_turn(lock);
        lock->waiting_writers--;
    }
    if (!result) lock->writer = current_thread();
    release(&lock->lock);
    return result;
}

EXPORT int pthread_rwlock_rdlock(pthread_rwlock_t *lock) { return lock_shared(lock, 0); }
EXPORT int pthread_rwlock_tryrdlock(pthread_rwlock_t *lock) { return lock_shared(lock, 1); }
EXPORT int pthread_rwlock_wrlock(pthread_rwlock_t *lock) { return lock_exclusive(lock, 0); }
EXPORT int pthread_rwlock_trywrlock(pthread_rwlock_t *lock) { return lock_exclusive(lock, 1); }

EXPORT int pthread_rwlock_unlock(pthread_rwlock_t *lock) {
    if (lock->signature != RWLOCK_SIGNATURE) return EINVAL;
    int result = 0;
    acquire(&lock->lock);
    if (lock->writer == current_thread()) {
        lock->writer = NULL;
    } else if (lock->readers) {
        lock->readers--;
    } else {
        result = EPERM;
    }
    int wake = !result && !lock->readers && lock->waiting;
    if (wake) lock->turns++;
    release(&lock->lock);
    if (wake) wake_all(&lock->turns);
    return result;
}

EXPORT int pthread_rwlockattr_init(long attributes[3]) { return pthread_condattr_init(attributes); }
EXPORT int pthread_rwlockattr_destroy(long attributes[3]) {
    return pthread_condattr_destroy(attributes);
}
EXPORT int pthread_rwlockattr_setpshared(long attributes[3], int shared) {
    return pthread_condattr_setpshared(attributes, shared);
}
EXPORT int pthread_rwlockattr_getpshared(const long attributes[3], int *shared) {
    return pthread_condattr_getpshared(attributes, shared);
}

// ---- Older atomic functions (libkern/OSAtomic.h) ----

// Each has a form that also orders other memory accesses. Both do that here.
#define BOTH(type, name, parameters, ...)                                                          \
    EXPORT type name parameters { return __VA_ARGS__; }                                            \
    EXPORT type name##Barrier parameters { return __VA_ARGS__; }
#define ADD(name, type)                                                                            \
    BOTH(type, OSAtomicAdd##name, (type amount, volatile type *value),                             \
         __atomic_add_fetch(value, amount, __ATOMIC_SEQ_CST))                                      \
    BOTH(type, OSAtomicIncrement##name, (volatile type *value),                                    \
         __atomic_add_fetch(value, 1, __ATOMIC_SEQ_CST))                                           \
    BOTH(type, OSAtomicDecrement##name, (volatile type *value),                                    \
         __atomic_sub_fetch(value, 1, __ATOMIC_SEQ_CST))
#define SWAP(name, type)                                                                           \
    BOTH(_Bool, OSAtomicCompareAndSwap##name, (type old, type new, type volatile *value),          \
         __atomic_compare_exchange_n(value, &old, new, 0, __ATOMIC_SEQ_CST, __ATOMIC_SEQ_CST))
ADD(32, int32_t)
ADD(64, int64_t)
SWAP(32, int32_t)
SWAP(64, int64_t)
SWAP(Int, int)
SWAP(Long, long)
SWAP(Ptr, void *)
EXPORT void OSMemoryBarrier(void) { __atomic_thread_fence(__ATOMIC_SEQ_CST); }

// A spin lock is one word that is 0 when it is free, as with os_unfair_lock.
EXPORT void OSSpinLockLock(struct lock *lock) { acquire(lock); }
EXPORT void OSSpinLockUnlock(struct lock *lock) { release(lock); }
EXPORT _Bool OSSpinLockTry(struct lock *lock) { return os_unfair_lock_trylock(lock); }
