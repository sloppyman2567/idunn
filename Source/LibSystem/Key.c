// Values that each thread has for a key, and functions that run once.
#include "Thread.h"

typedef void destructor(void *);

static struct {
    int in_use;
    destructor *destroy;
} keys[KEY_COUNT];
struct lock keys_lock;

// Sets the destructor of a fixed key. These can be used without this call.
EXPORT int pthread_key_init_np(int key, destructor *destroy) {
    if (key < FIRST_FIXED_KEY || key >= FIRST_KEY) return EINVAL;
    acquire(&keys_lock);
    keys[key].destroy = destroy;
    release(&keys_lock);
    return 0;
}

EXPORT int pthread_key_create(unsigned long *key, destructor *destroy) {
    int result = EAGAIN;
    acquire(&keys_lock);
    for (unsigned long i = FIRST_KEY; i < KEY_COUNT; i++) {
        if (keys[i].in_use) continue;
        keys[i].in_use = 1;
        keys[i].destroy = destroy;
        *key = i;
        result = 0;
        break;
    }
    release(&keys_lock);
    return result;
}

static int is_created(unsigned long key) {
    return key >= FIRST_KEY && key < KEY_COUNT && keys[key].in_use;
}

// A key that gets this number later starts with NULL on every thread.
EXPORT int pthread_key_delete(unsigned long key) {
    acquire(&keys_lock);
    int known = is_created(key);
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
    if (!is_created(key) && (key < FIRST_FIXED_KEY || key >= FIRST_KEY)) return EINVAL;
    current_thread()->values[key] = (void *)value;
    return 0;
}

// Returns whether there was a value to destroy.
static int destroy_values(struct thread *thread, int first, int end) {
    int found = 0;
    for (int i = first; i < end; i++) {
        void *value = thread->values[i];
        destructor *destroy = keys[i].destroy;
        if (!value || !destroy) continue;
        thread->values[i] = NULL;
        destroy(value);
        found = 1;
    }
    return found;
}

void run_key_destructors(struct thread *thread) {
    // A destructor may set values again (PTHREAD_DESTRUCTOR_ITERATIONS).
    int again = 1;
    for (int round = 0; round < 4 && again; round++) {
        // The fixed keys last, as in Apple's library.
        again = destroy_values(thread, FIRST_KEY, KEY_COUNT);
        again |= destroy_values(thread, FIRST_FIXED_KEY, FIRST_KEY);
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
