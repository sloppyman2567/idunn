// Threads, locks and atomic operations, on pthreads.
#include "../LibSystem/Pthread.h"
#include "Sdl2.h"

enum { MUTEX_TIMEDOUT = 1 };
#define WAIT_FOREVER UINT32_MAX

// Threads

typedef struct {
    pthread_t handle;
    int (*function)(void *);
    void *argument;
    char *name;
    int result;
    int users; // the thread itself, and the program until it waits or detaches
} SDL_Thread;

static void drop(SDL_Thread *thread) {
    if (__atomic_sub_fetch(&thread->users, 1, __ATOMIC_ACQ_REL)) return;
    free(thread->name);
    free(thread);
}

static void *run(void *argument) {
    SDL_Thread *thread = argument;
    if (thread->name) pthread_setname_np(thread->name);
    thread->result = thread->function(thread->argument);
    drop(thread);
    return NULL;
}

EXPORT SDL_Thread *SDL_CreateThreadWithStackSize(int (*function)(void *), const char *name,
                                                 size_t stack_size, void *argument) {
    SDL_Thread *thread = calloc(1, sizeof *thread);
    if (!thread) {
        set_error("out of memory");
        return NULL;
    }
    thread->function = function;
    thread->argument = argument;
    thread->users = 2;
    if (name) {
        size_t size = strlen(name) + 1;
        thread->name = malloc(size);
        if (thread->name) memcpy(thread->name, name, size);
    }
    pthread_attr_t attributes;
    pthread_attr_init(&attributes);
    if (stack_size) pthread_attr_setstacksize(&attributes, (stack_size + 16383) & ~16383ul);
    if (pthread_create(&thread->handle, &attributes, run, thread)) {
        set_error("could not create a thread");
        free(thread->name);
        free(thread);
        return NULL;
    }
    return thread;
}
EXPORT SDL_Thread *SDL_CreateThread(int (*function)(void *), const char *name, void *argument) {
    return SDL_CreateThreadWithStackSize(function, name, 0, argument);
}

EXPORT void SDL_WaitThread(SDL_Thread *thread, int *result) {
    if (!thread) return;
    pthread_join(thread->handle, NULL);
    if (result) *result = thread->result;
    drop(thread);
}
EXPORT void SDL_DetachThread(SDL_Thread *thread) {
    if (!thread) return;
    pthread_detach(thread->handle);
    drop(thread);
}
EXPORT const char *SDL_GetThreadName(SDL_Thread *thread) { return thread ? thread->name : NULL; }

EXPORT unsigned long SDL_ThreadID(void) {
    uint64_t id;
    pthread_threadid_np(NULL, &id);
    return id;
}
EXPORT unsigned long SDL_GetThreadID(SDL_Thread *thread) {
    uint64_t id;
    pthread_threadid_np(thread ? thread->handle : NULL, &id);
    return id;
}
EXPORT int SDL_SetThreadPriority(int priority) {
    (void)priority; // has no effect
    return 0;
}

EXPORT unsigned SDL_TLSCreate(void) {
    unsigned long key;
    return pthread_key_create(&key, NULL) ? 0 : (unsigned)key;
}
EXPORT void *SDL_TLSGet(unsigned key) { return pthread_getspecific(key); }
EXPORT int SDL_TLSSet(unsigned key, const void *value, void (*destroy)(void *)) {
    if (destroy) return set_error("Idunn does not run SDL_TLSSet destructors yet");
    return pthread_setspecific(key, value) ? set_error("no such key") : 0;
}

// Mutexes can be locked again by the thread that holds them.

EXPORT pthread_mutex_t *SDL_CreateMutex(void) {
    pthread_mutex_t *mutex = malloc(sizeof *mutex);
    if (mutex) *mutex = (pthread_mutex_t)PTHREAD_RECURSIVE_MUTEX_INITIALIZER;
    return mutex;
}
EXPORT void SDL_DestroyMutex(pthread_mutex_t *mutex) { free(mutex); }
EXPORT int SDL_LockMutex(pthread_mutex_t *mutex) {
    if (!mutex) return 0;
    return pthread_mutex_lock(mutex) ? set_error("could not lock the mutex") : 0;
}
EXPORT int SDL_TryLockMutex(pthread_mutex_t *mutex) {
    if (!mutex) return 0;
    int result = pthread_mutex_trylock(mutex);
    if (result == EBUSY) return MUTEX_TIMEDOUT;
    return result ? set_error("could not lock the mutex") : 0;
}
EXPORT int SDL_UnlockMutex(pthread_mutex_t *mutex) {
    if (!mutex) return 0;
    return pthread_mutex_unlock(mutex) ? set_error("the thread does not hold the mutex") : 0;
}

// Conditions

EXPORT pthread_cond_t *SDL_CreateCond(void) {
    pthread_cond_t *condition = malloc(sizeof *condition);
    if (condition) *condition = (pthread_cond_t)PTHREAD_COND_INITIALIZER;
    return condition;
}
EXPORT void SDL_DestroyCond(pthread_cond_t *condition) { free(condition); }
EXPORT int SDL_CondSignal(pthread_cond_t *condition) {
    return pthread_cond_signal(condition) ? set_error("no condition") : 0;
}
EXPORT int SDL_CondBroadcast(pthread_cond_t *condition) {
    return pthread_cond_broadcast(condition) ? set_error("no condition") : 0;
}
EXPORT int SDL_CondWaitTimeout(pthread_cond_t *condition, pthread_mutex_t *mutex,
                               uint32_t milliseconds) {
    int result;
    if (milliseconds == WAIT_FOREVER) {
        result = pthread_cond_wait(condition, mutex);
    } else {
        struct timespec time = {milliseconds / 1000, milliseconds % 1000 * 1000000L};
        result = pthread_cond_timedwait_relative_np(condition, mutex, &time);
    }
    if (result == ETIMEDOUT) return MUTEX_TIMEDOUT;
    return result ? set_error("could not wait for the condition") : 0;
}
EXPORT int SDL_CondWait(pthread_cond_t *condition, pthread_mutex_t *mutex) {
    return SDL_CondWaitTimeout(condition, mutex, WAIT_FOREVER);
}

// Semaphores

typedef struct {
    pthread_mutex_t mutex;
    pthread_cond_t condition;
    uint32_t value;
} SDL_sem;

EXPORT SDL_sem *SDL_CreateSemaphore(uint32_t value) {
    SDL_sem *semaphore = malloc(sizeof *semaphore);
    if (semaphore) {
        *semaphore = (SDL_sem){PTHREAD_RECURSIVE_MUTEX_INITIALIZER, PTHREAD_COND_INITIALIZER, value};
    }
    return semaphore;
}
EXPORT void SDL_DestroySemaphore(SDL_sem *semaphore) { free(semaphore); }
EXPORT uint32_t SDL_SemValue(SDL_sem *semaphore) {
    return __atomic_load_n(&semaphore->value, __ATOMIC_ACQUIRE);
}
EXPORT int SDL_SemPost(SDL_sem *semaphore) {
    pthread_mutex_lock(&semaphore->mutex);
    semaphore->value++;
    pthread_cond_signal(&semaphore->condition);
    pthread_mutex_unlock(&semaphore->mutex);
    return 0;
}
EXPORT int SDL_SemWaitTimeout(SDL_sem *semaphore, uint32_t milliseconds) {
    uint32_t start = SDL_GetTicks();
    int result = 0;
    pthread_mutex_lock(&semaphore->mutex);
    while (!semaphore->value && !result) {
        uint32_t passed = SDL_GetTicks() - start;
        if (milliseconds != WAIT_FOREVER && passed >= milliseconds) {
            result = MUTEX_TIMEDOUT;
        } else {
            uint32_t rest = milliseconds == WAIT_FOREVER ? WAIT_FOREVER : milliseconds - passed;
            if (SDL_CondWaitTimeout(&semaphore->condition, &semaphore->mutex, rest) < 0) result = -1;
        }
    }
    if (!result) semaphore->value--;
    pthread_mutex_unlock(&semaphore->mutex);
    return result;
}
EXPORT int SDL_SemTryWait(SDL_sem *semaphore) { return SDL_SemWaitTimeout(semaphore, 0); }
EXPORT int SDL_SemWait(SDL_sem *semaphore) { return SDL_SemWaitTimeout(semaphore, WAIT_FOREVER); }

// Atomic operations and spinlocks

EXPORT int SDL_AtomicCAS(int *value, int old, int new) {
    return __atomic_compare_exchange_n(value, &old, new, 0, __ATOMIC_SEQ_CST, __ATOMIC_SEQ_CST);
}
EXPORT int SDL_AtomicCASPtr(void **value, void *old, void *new) {
    return __atomic_compare_exchange_n(value, &old, new, 0, __ATOMIC_SEQ_CST, __ATOMIC_SEQ_CST);
}
EXPORT int SDL_AtomicSet(int *value, int new) {
    return __atomic_exchange_n(value, new, __ATOMIC_SEQ_CST);
}
EXPORT void *SDL_AtomicSetPtr(void **value, void *new) {
    return __atomic_exchange_n(value, new, __ATOMIC_SEQ_CST);
}
EXPORT int SDL_AtomicGet(int *value) { return __atomic_load_n(value, __ATOMIC_SEQ_CST); }
EXPORT void *SDL_AtomicGetPtr(void **value) { return __atomic_load_n(value, __ATOMIC_SEQ_CST); }
EXPORT int SDL_AtomicAdd(int *value, int more) {
    return __atomic_fetch_add(value, more, __ATOMIC_SEQ_CST);
}
EXPORT void SDL_MemoryBarrierReleaseFunction(void) { __atomic_thread_fence(__ATOMIC_RELEASE); }
EXPORT void SDL_MemoryBarrierAcquireFunction(void) { __atomic_thread_fence(__ATOMIC_ACQUIRE); }

EXPORT int SDL_AtomicTryLock(int *lock) {
    return __atomic_exchange_n(lock, 1, __ATOMIC_ACQUIRE) == 0;
}
EXPORT void SDL_AtomicLock(int *lock) {
    while (!SDL_AtomicTryLock(lock)) sched_yield();
}
EXPORT void SDL_AtomicUnlock(int *lock) { __atomic_store_n(lock, 0, __ATOMIC_RELEASE); }
