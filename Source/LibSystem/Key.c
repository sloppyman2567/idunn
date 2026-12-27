// Values that each thread has for a key, and functions that run once.
#include "Thread.h"

typedef void destructor(void *);

static struct {
    int in_use;
    destructor *destroy;
} keys[KEY_COUNT];
struct lock keys_lock;

// Swift's library uses these without asking for them, as Apple reserved them for it.
enum { FIRST_SWIFT_KEY = 100, SWIFT_KEY_COUNT = 10 };
EXPORT int pthread_key_init_np(int key, destructor *destroy) {
    if (key < FIRST_SWIFT_KEY || key >= FIRST_SWIFT_KEY + SWIFT_KEY_COUNT) return EINVAL;
    acquire(&keys_lock);
    keys[key].in_use = 1;
    keys[key].destroy = destroy;
    release(&keys_lock);
    return 0;
}

// Key 0 stays unused, because programs take it for "no key".
EXPORT int pthread_key_create(unsigned long *key, destructor *destroy) {
    int result = EAGAIN;
    acquire(&keys_lock);
    for (unsigned long i = 1; i < KEY_COUNT; i++) {
        if (keys[i].in_use || (i >= FIRST_SWIFT_KEY && i < FIRST_SWIFT_KEY + SWIFT_KEY_COUNT)) continue;
        keys[i].in_use = 1;
        keys[i].destroy = destroy;
        *key = i;
        result = 0;
        break;
    }
    release(&keys_lock);
    return result;
}

static int is_key(unsigned long key) { return key < KEY_COUNT && keys[key].in_use; }

// A key that gets this number later starts with NULL on every thread.
EXPORT int pthread_key_delete(unsigned long key) {
    acquire(&keys_lock);
    int known = is_key(key);
    if (known) {
        keys[key].in_use = 0;
        keys[key].destroy = NULL;
        acquire(&threads_lock);
        for (struct thread *thread = all_threads; thread; thread = thread->next) {
            thread->values[key] = NULL;
        }
        release(&threads_lock);
    }
    release(&keys_lock);
    return known ? 0 : EINVAL;
}

EXPORT void *pthread_getspecific(unsigned long key) {
    return key < KEY_COUNT ? current_thread()->values[key] : NULL;
}

EXPORT int pthread_setspecific(unsigned long key, const void *value) {
    if (!is_key(key)) return EINVAL;
    current_thread()->values[key] = (void *)value;
    return 0;
}

void run_key_destructors(struct thread *thread) {
    // A destructor may set values again (PTHREAD_DESTRUCTOR_ITERATIONS).
    int again = 1;
    for (int round = 0; round < 4 && again; round++) {
        again = 0;
        for (int i = 1; i < KEY_COUNT; i++) {
            void *value = thread->values[i];
            destructor *destroy = keys[i].destroy;
            if (!value || !destroy) continue;
            thread->values[i] = NULL;
            destroy(value);
            again = 1;
        }
    }
}

// PTHREAD_ONCE_INIT sets the signature and zeros the rest.
struct once {
    long signature;
    uint32_t state;
};
enum { NOT_RUN, RUNNING, DONE };

EXPORT int pthread_once(struct once *once, void (*function)(void)) {
    if (__atomic_load_n(&once->state, __ATOMIC_ACQUIRE) == DONE) return 0;
    uint32_t state = NOT_RUN;
    if (__atomic_compare_exchange_n(&once->state, &state, RUNNING, 0, __ATOMIC_ACQUIRE,
                                    __ATOMIC_ACQUIRE)) {
        function();
        __atomic_store_n(&once->state, DONE, __ATOMIC_RELEASE);
        wake_all(&once->state);
        return 0;
    }
    while (__atomic_load_n(&once->state, __ATOMIC_ACQUIRE) != DONE) {
        wait_on(&once->state, RUNNING, NULL);
    }
    return 0;
}
