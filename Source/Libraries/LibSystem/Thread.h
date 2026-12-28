// What the thread files share. The public types keep the macOS layout: their
// size, the signature, and the cleanup list that pthread_cleanup_push uses.
#pragma once

#include "LibSystem.h"

// The slots of `values`, numbered as in Apple's libpthread. Compiled programs
// read them without asking us.
enum {
    SLOT_SELF = 0,
    SLOT_ERRNO = 1, // the address of errno
    SLOT_PORT = 3,
    FIRST_FIXED_KEY = 10, // Apple gave these to its libraries, such as Swift's
    FIRST_KEY = 256, // pthread_key_create begins here
    KEY_COUNT = FIRST_KEY + 512, // PTHREAD_KEYS_MAX
};

struct cleanup {
    void (*routine)(void *);
    void *argument;
    struct cleanup *next;
};

// Lives at the top of the thread's own mapping. TPIDRRO_EL0 points to `values`.
// What our libSystem keeps for each thread has to be here: lld makes a wrong
// descriptor for a _Thread_local variable in the library that defines
// _tlv_bootstrap.
// The last users and groups that a thread looked up (Users.c).
enum { USER_BY_NAME, USER_BY_NUMBER, GROUP_BY_NAME, GROUP_BY_NUMBER, ENTRY_COUNT };

struct thread {
    long signature;
    struct cleanup *cleanup_stack;
    char *locals; // thread-local variables; _tlv_bootstrap reads it
    int error_number;
    uint32_t state; // see Thread.c
    void *(*start)(void *);
    void *argument;
    void *result;
    void *mapping; // NULL for the main thread
    size_t mapping_size;
    void *stack_top;
    size_t stack_size;
    uint64_t id;
    struct local_destructor *local_destructors;
    struct thread *next, **link; // in the list of all threads
    int cancel_state, cancel_type;
    unsigned port; // a Mach port name
    unsigned reply_port; // of mig_get_reply_port, or 0
    void *locale; // of uselocale, or NULL
    char *load_error; // of dlopen and dlsym, or NULL
    _Bool has_load_error; // since the last dlerror
    void *host; // of gethostbyname, or NULL
    void *entries[ENTRY_COUNT]; // of getpwnam and others, or NULL
    struct frame *queue_frame; // see Queue.c
    char name[64];
    void *values[KEY_COUNT];
};
_Static_assert(sizeof(struct thread) <= 8192, "larger than _opaque_pthread_t");

static inline struct thread *current_thread(void) {
    char *values;
    __asm__("mrs %0, tpidrro_el0" : "=r"(values));
    return (struct thread *)(values - offsetof(struct thread, values));
}

typedef struct {
    long signature;
    size_t stack_size, guard_size;
    void *stack_top;
    int detached, inherit, policy, scope, priority;
} pthread_attr_t;
_Static_assert(sizeof(pthread_attr_t) <= 64, "larger than _opaque_pthread_attr_t");

// Written by the runner (Source/Runner.rs) before the program starts.
extern struct startup {
    void *stack_top;
    size_t stack_size;
    size_t locals_size;
    size_t locals_alignment;
    const struct template *templates; // see Thread.c
    size_t template_count;
    const struct image *images; // see Images.c
    size_t image_count;
    const size_t *start_order; // see Images.c
} idunn_startup;

// Thread.c
extern struct thread *all_threads;
extern struct lock threads_lock;
void start_main_thread(void);
void forget_other_threads(void); // in the child of a fork
void run_local_destructors(void);
void run_key_destructors(struct thread *thread); // Key.c
// Give all threads the thread-local variables from the template `first` on.
void add_templates(const struct template *templates, size_t count, size_t first);

// Images.c. No other thread is loading a library while these are held.
void lock_images(void);
void unlock_images(void);
extern struct lock images_lock;

// Process.c holds these during a fork, in this order. A thread that holds one
// takes only later ones.
void _malloc_fork_prepare(void), _malloc_fork_parent(void), _malloc_fork_child(void); // Malloc.c
extern struct lock exit_lock, streams_lock, zone_lock, environment_lock, keys_lock;
void free_streams_of_other_threads(void); // Stdio.c, in the child of a fork
void forget_workers(void); // Queue.c, in the child of a fork

// Wait until the value may have changed. NULL waits without an end. Returns 0,
// or ETIMEDOUT; it can also return early.
int wait_on(uint32_t *address, uint32_t expected, const uint64_t *nanoseconds);
void wake_one(uint32_t *address);
void wake_all(uint32_t *address);
