// Threads, their locks and their variables. Returns 42, or the number of the
// check that failed. The first argument chooses how the program ends.
//
// With -DREAL_HEADERS it uses the system's headers instead of the declarations
// below, to check these and the layouts against macOS's:
//   zig cc -target aarch64-macos.14.0 -DREAL_HEADERS Fixtures/Threads.c
#ifdef REAL_HEADERS
#include <errno.h>
#include <mach/mach.h>
#include <pthread.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <time.h>
#include <unistd.h>
#else
typedef struct thread *pthread_t;
typedef struct { long signature; char data[56]; } pthread_mutex_t, pthread_attr_t;
typedef struct { long signature; char data[8]; } pthread_mutexattr_t, pthread_once_t;
typedef struct { long signature; char data[40]; } pthread_cond_t;
typedef struct { long signature; char data[192]; } pthread_rwlock_t;
typedef unsigned long pthread_key_t, size_t;
struct timespec { long tv_sec, tv_nsec; };
#define PTHREAD_MUTEX_INITIALIZER {0x32AAABA7, {0}}
#define PTHREAD_RECURSIVE_MUTEX_INITIALIZER {0x32AAABA2, {0}}
#define PTHREAD_COND_INITIALIZER {0x3CB0B1BB, {0}}
#define PTHREAD_RWLOCK_INITIALIZER {0x2DA8B3B4, {0}}
#define PTHREAD_ONCE_INIT {0x30B1BCBA, {0}}
#define PTHREAD_MUTEX_ERRORCHECK 1
#define PTHREAD_CREATE_DETACHED 2
#define EPERM 1
#define ENOENT 2
#define EBADF 9
#define EDEADLK 11
#define ESRCH 3
#define EBUSY 16
#define EINVAL 22
#define ETIMEDOUT 60
#define CLOCK_REALTIME 0
#define CLOCK_MONOTONIC 6
#define PROT_READ 1
#define PROT_WRITE 2
#define MAP_PRIVATE 2
#define MAP_FIXED 0x10
#define MAP_ANON 0x1000
#define NULL ((void *)0)
int pthread_create(pthread_t *, const pthread_attr_t *, void *(*)(void *), void *);
int pthread_join(pthread_t, void **), pthread_detach(pthread_t);
void pthread_exit(void *) __attribute__((noreturn));
pthread_t pthread_self(void);
int pthread_attr_init(pthread_attr_t *), pthread_attr_setdetachstate(pthread_attr_t *, int);
int pthread_attr_setstacksize(pthread_attr_t *, size_t);
int pthread_setcancelstate(int, int *), pthread_sigmask(int, const unsigned *, unsigned *);
int pthread_mutex_init(pthread_mutex_t *, const pthread_mutexattr_t *);
int pthread_mutex_lock(pthread_mutex_t *), pthread_mutex_trylock(pthread_mutex_t *);
int pthread_mutex_unlock(pthread_mutex_t *), pthread_mutex_destroy(pthread_mutex_t *);
int pthread_mutexattr_init(pthread_mutexattr_t *), pthread_mutexattr_settype(pthread_mutexattr_t *, int);
int pthread_cond_wait(pthread_cond_t *, pthread_mutex_t *), pthread_cond_signal(pthread_cond_t *);
int pthread_cond_broadcast(pthread_cond_t *), pthread_cond_init(pthread_cond_t *, const void *);
int pthread_cond_destroy(pthread_cond_t *);
int pthread_cond_timedwait(pthread_cond_t *, pthread_mutex_t *, const struct timespec *);
int pthread_rwlock_rdlock(pthread_rwlock_t *), pthread_rwlock_wrlock(pthread_rwlock_t *);
int pthread_rwlock_trywrlock(pthread_rwlock_t *), pthread_rwlock_unlock(pthread_rwlock_t *);
int pthread_once(pthread_once_t *, void (*)(void));
int pthread_key_create(pthread_key_t *, void (*)(void *)), pthread_key_delete(pthread_key_t);
int pthread_setspecific(pthread_key_t, const void *);
void *pthread_getspecific(pthread_key_t);
int clock_gettime(int, struct timespec *), nanosleep(const struct timespec *, struct timespec *);
int usleep(unsigned), pipe(int *), close(int), atoi(const char *), sched_yield(void);
long read(int, void *, size_t), write(int, const void *, size_t);
void *malloc(size_t), *mmap(void *, size_t, int, int, int, long);
void free(void *), exit(int) __attribute__((noreturn));
typedef struct file FILE;
FILE *fopen(const char *, const char *);
int fclose(FILE *), fflush(FILE *);
int munmap(void *, size_t), printf(const char *, ...), strcmp(const char *, const char *), getchar(void);
int *__error(void);
#define errno (*__error())
#endif

#define THREADS 4

static pthread_mutex_t mutex = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t condition = PTHREAD_COND_INITIALIZER;
static int failed;
static void fail(int number) { __atomic_store_n(&failed, number, __ATOMIC_SEQ_CST); }

// Start THREADS threads with the numbers from 0 and wait for them.
static void run_all(void *(*function)(void *)) {
    pthread_t threads[THREADS];
    for (long i = 0; i < THREADS; i++) {
        if (pthread_create(&threads[i], NULL, function, (void *)i)) fail(1);
    }
    for (long i = 0; i < THREADS; i++) {
        void *result = NULL;
        if (pthread_join(threads[i], &result) || result != (void *)(i + 100)) fail(2);
    }
}

// Variables of each thread.

static _Thread_local int counted = 5;
static _Thread_local char zeros[100];
static _Thread_local _Alignas(64) long aligned = 7;

static void *use_own_variables(void *argument) {
    long number = (long)argument;
    if (counted != 5 || zeros[99] || aligned != 7 || (unsigned long)&aligned % 64) fail(10);
    for (int i = 0; i < 1000; i++) {
        counted += (int)number;
        zeros[99]++;
        errno = (int)number;
        if (i % 100 == 0) usleep(100);
        if (errno != (int)number) fail(11);
    }
    if (counted != 5 + 1000 * number || zeros[99] != (char)1000) fail(12);
    return (void *)(number + 100);
}

// Settings of each thread. A new one takes over the blocked signals.
static void *check_settings(void *blocked) {
    int old = -1;
    if (pthread_setcancelstate(0, &old) || pthread_setcancelstate(1, &old)) fail(14);
#ifndef REAL_HEADERS
    unsigned set = 0;
    if (old != 0 || pthread_sigmask(1, NULL, &set) || set != *(unsigned *)blocked) fail(15);
    if (pthread_sigmask(2, blocked, NULL) || pthread_sigmask(1, NULL, &set) || set) fail(16);
#endif
    return NULL;
}
static void check_inherited(void) {
    unsigned set = 0x4002, none = 0;
#ifndef REAL_HEADERS
    pthread_sigmask(3, &set, NULL);
#endif
    pthread_t thread;
    pthread_create(&thread, NULL, check_settings, &set);
    pthread_join(thread, NULL);
#ifndef REAL_HEADERS
    pthread_sigmask(3, &none, &none);
    if (none != set) fail(17);
#endif
}

// Locks.

static long total, locked_total;
static pthread_mutex_t recursive = PTHREAD_RECURSIVE_MUTEX_INITIALIZER;

static void *count_up(void *argument) {
    for (int i = 0; i < 20000; i++) {
        pthread_mutex_lock(&mutex);
        total++;
        pthread_mutex_unlock(&mutex);
        pthread_mutex_lock(&recursive);
        pthread_mutex_lock(&recursive);
        locked_total++;
        pthread_mutex_unlock(&recursive);
        pthread_mutex_unlock(&recursive);
    }
    return (char *)argument + 100;
}

static void *try_locked(void *other) { return (void *)(long)pthread_mutex_trylock(other); }

static void check_mutex_rules(void) {
    pthread_mutexattr_t attributes;
    pthread_mutex_t checked;
    pthread_mutexattr_init(&attributes);
    pthread_mutexattr_settype(&attributes, PTHREAD_MUTEX_ERRORCHECK);
    pthread_mutex_init(&checked, &attributes);
    if (pthread_mutex_unlock(&checked) != EPERM) fail(20);
    if (pthread_mutex_lock(&checked) || pthread_mutex_lock(&checked) != EDEADLK) fail(21);
    pthread_t thread;
    void *result = NULL;
    pthread_create(&thread, NULL, try_locked, &checked);
    pthread_join(thread, &result);
    if ((long)result != EBUSY) fail(22);
    if (pthread_mutex_unlock(&checked) || pthread_mutex_destroy(&checked)) fail(23);
    if (pthread_join(pthread_self(), NULL) != EDEADLK) fail(24);
}

// A queue between threads.

static int queue[8], queue_size, received[1000];
static pthread_cond_t has_room = PTHREAD_COND_INITIALIZER;

static void *use_queue(void *argument) {
    long number = (long)argument;
    for (int i = 0; i < 500; i++) {
        pthread_mutex_lock(&mutex);
        if (number % 2) {
            while (queue_size == 8) pthread_cond_wait(&has_room, &mutex);
            queue[queue_size++] = (int)(number / 2) * 500 + i;
            pthread_cond_signal(&condition);
        } else {
            while (queue_size == 0) pthread_cond_wait(&condition, &mutex);
            received[queue[--queue_size]]++;
            pthread_cond_signal(&has_room);
        }
        pthread_mutex_unlock(&mutex);
    }
    return (void *)(number + 100);
}

// Conditions that go away right after the threads were woken.
struct gate {
    pthread_mutex_t lock;
    pthread_cond_t open;
    int is_open;
};
static void *pass_gate(void *argument) {
    struct gate *gate = argument;
    pthread_mutex_lock(&gate->lock);
    while (!gate->is_open) pthread_cond_wait(&gate->open, &gate->lock);
    pthread_mutex_unlock(&gate->lock);
    return NULL;
}
static void check_destroy(void) {
    for (int round = 0; round < 50; round++) {
        struct gate gate = {PTHREAD_MUTEX_INITIALIZER, PTHREAD_COND_INITIALIZER, 0};
        pthread_t threads[THREADS];
        for (int i = 0; i < THREADS; i++) pthread_create(&threads[i], NULL, pass_gate, &gate);
        if (round % 2) usleep(200);
        pthread_mutex_lock(&gate.lock);
        gate.is_open = 1;
        pthread_cond_broadcast(&gate.open);
        // The threads that come later do not wait any more.
        if (pthread_cond_destroy(&gate.open)) fail(34);
        pthread_mutex_unlock(&gate.lock);
        for (int i = 0; i < THREADS; i++) pthread_join(threads[i], NULL);
    }
}

static void check_timeout(void) {
    struct timespec start, until, end;
    clock_gettime(CLOCK_MONOTONIC, &start);
    clock_gettime(CLOCK_REALTIME, &until);
    until.tv_nsec += 30000000;
    if (until.tv_nsec >= 1000000000) {
        until.tv_nsec -= 1000000000;
        until.tv_sec++;
    }
    pthread_mutex_lock(&mutex);
    int result = 0;
    while (!result) result = pthread_cond_timedwait(&condition, &mutex, &until);
    pthread_mutex_unlock(&mutex);
    clock_gettime(CLOCK_MONOTONIC, &end);
    long passed = (end.tv_sec - start.tv_sec) * 1000000000 + end.tv_nsec - start.tv_nsec;
    if (result != ETIMEDOUT || passed < 25000000) fail(30);
}

// A read-write lock keeps the pair equal.
static pthread_rwlock_t shared = PTHREAD_RWLOCK_INITIALIZER;
static long pair[2];

static void *use_pair(void *argument) {
    for (int i = 0; i < 5000; i++) {
        if (i % 10 == 0) {
            pthread_rwlock_wrlock(&shared);
            pair[0]++;
            if (i % 100 == 0) sched_yield();
            pair[1]++;
        } else {
            pthread_rwlock_rdlock(&shared);
            if (pair[0] != pair[1] || pthread_rwlock_trywrlock(&shared) != EBUSY) fail(31);
        }
        pthread_rwlock_unlock(&shared);
    }
    return (char *)argument + 100;
}

// Once, keys and their destructors.

static pthread_once_t once = PTHREAD_ONCE_INIT;
static int once_count, destroyed;
static pthread_key_t key;
static void run_once(void) {
    usleep(2000);
    once_count++;
}
static void destroy(void *value) { __atomic_add_fetch(&destroyed, (int)(long)value, __ATOMIC_SEQ_CST); }

// Unity and Swift's library read a thread's values without a call. The first
// slots have a fixed meaning.
unsigned pthread_mach_thread_np(pthread_t);
static void check_slots(void) {
    void **slots;
    __asm__("mrs %0, tpidrro_el0" : "=r"(slots));
    if (key < 256 || slots[key] != pthread_getspecific(key)) fail(45);
    slots[key] = &once;
    if (pthread_getspecific(key) != &once) fail(46);
    slots[key] = NULL;
    if (slots[0] != pthread_self() || slots[1] != &errno) fail(47);
    if ((unsigned)(unsigned long)slots[3] != pthread_mach_thread_np(pthread_self())) fail(48);
}

static void *use_key(void *argument) {
    long number = (long)argument;
    pthread_once(&once, run_once);
    if (once_count != 1) fail(40);
    if (pthread_getspecific(key)) fail(41);
    pthread_setspecific(key, &key);
    check_slots();
    pthread_setspecific(key, (void *)(number + 1));
    usleep(500);
    if (pthread_getspecific(key) != (void *)(number + 1)) fail(42);
    pthread_exit((void *)(number + 100));
}

// The heap, and memory that comes and goes while other threads run.
static void *use_memory(void *argument) {
    unsigned state = (unsigned)(long)argument + 1;
    unsigned char *blocks[64] = {0};
    unsigned sizes[64];
    for (int i = 0; i < 6000; i++) {
        state = state * 1103515245 + 12345;
        unsigned slot = state >> 16 & 63;
        if (blocks[slot]) {
            if (blocks[slot][0] != slot || blocks[slot][sizes[slot] - 1] != slot) fail(50);
            free(blocks[slot]);
        }
        sizes[slot] = i % 400 == 0 ? 100000 : (state >> 8 & 1023) + 1;
        blocks[slot] = malloc(sizes[slot]);
        blocks[slot][0] = blocks[slot][sizes[slot] - 1] = (unsigned char)slot;
        if (i % 60 == 0) {
            char *page = mmap(NULL, 16384, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON, -1, 0);
            if (page[16383]) fail(51);
            page[16383] = 1;
            munmap(page, 16384);
        }
    }
    for (int i = 0; i < 64; i++) free(blocks[i]);
    return (char *)argument + 100;
}

// New pages replace a mapping that another thread reads.
static volatile char *replaced;
static int stop_reading;
static void *read_replaced(void *argument) {
    while (!__atomic_load_n(&stop_reading, __ATOMIC_ACQUIRE)) (void)*replaced;
    return argument;
}
static void check_replace(void) {
    pthread_t thread;
    char *page = mmap(NULL, 65536, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON, -1, 0);
    replaced = page;
    pthread_create(&thread, NULL, read_replaced, NULL);
    for (int i = 0; i < 300; i++) {
        page[0] = 1;
        int flags = MAP_PRIVATE | MAP_ANON | MAP_FIXED;
        if (mmap(page, 65536, PROT_READ | PROT_WRITE, flags, -1, 0) != page || page[0]) fail(52);
    }
    __atomic_store_n(&stop_reading, 1, __ATOMIC_RELEASE);
    pthread_join(thread, NULL);
    munmap(page, 65536);
}

// Streams that come and go while others are flushed.
static void *use_streams(void *argument) {
    for (int i = 0; i < 200; i++) {
        FILE *file = fopen("/dev/null", "w");
        if (!file || fflush(NULL) || fclose(file)) fail(53);
    }
    return (char *)argument + 100;
}

// One thread sleeps in read until another one writes.
static int ends[2];
static void *read_pipe(void *argument) {
    long sum = 0;
    int value;
    while (read(ends[0], &value, sizeof value) == sizeof value) sum += value;
    return (void *)sum;
}
static void check_pipe(void) {
    pthread_t thread;
    void *sum = NULL;
    if (pipe(ends) || pthread_create(&thread, NULL, read_pipe, NULL)) fail(60);
    usleep(5000);
    for (int i = 1; i <= 100; i++) {
        if (write(ends[1], &i, sizeof i) != sizeof i) fail(61);
    }
    close(ends[1]);
    pthread_join(thread, &sum);
    if ((long)sum != 5050) fail(62);
    // More than the pipe holds.
    static char block[300000];
    pipe(ends);
    pthread_create(&thread, NULL, read_pipe, NULL);
    if (write(ends[1], block, sizeof block) != sizeof block) fail(63);
    close(ends[1]);
    pthread_join(thread, NULL);
}

// Detached threads, and more threads than run at once.
// Mach semaphores: a ring of threads that each let the next one go on.
#ifndef REAL_HEADERS
extern unsigned mach_task_self_;
typedef struct { unsigned tv_sec; int tv_nsec; } mach_timespec_t;
int semaphore_create(unsigned task, unsigned *, int policy, int value), semaphore_destroy(unsigned task, unsigned);
int semaphore_signal(unsigned), semaphore_wait(unsigned), semaphore_timedwait(unsigned, mach_timespec_t);
#endif
static unsigned ring[THREADS], turns;
static void *pass_on(void *argument) {
    long number = (long)argument;
    for (unsigned i = 0; i < 300; i++) {
        if (semaphore_wait(ring[number])) fail(74);
        if (turns++ != i * THREADS + (unsigned)number) fail(75); // only one thread runs at a time
        if (semaphore_signal(ring[(number + 1) % THREADS])) fail(76);
    }
    return (char *)argument + 100;
}
static void *wait_for_end(void *argument) { return (void *)(long)semaphore_wait(*(unsigned *)argument); }
static void check_semaphores(void) {
    for (int i = 0; i < THREADS; i++) {
        if (semaphore_create(mach_task_self_, &ring[i], 0, i == 0) || !ring[i]) fail(77);
    }
    run_all(pass_on);
    mach_timespec_t none = {0, 0}, little = {0, 1000000}, wrong = {0, 1000000000};
    if (semaphore_timedwait(ring[0], none) || semaphore_timedwait(ring[0], none) != 49) fail(78);
    if (semaphore_timedwait(ring[0], little) != 49 || semaphore_timedwait(ring[0], wrong) != 18) fail(79);
    // Who waits is told that the semaphore is gone.
    pthread_t thread;
    void *result;
    if (pthread_create(&thread, NULL, wait_for_end, &ring[0])) fail(81);
    usleep(2000);
    for (int i = 0; i < THREADS; i++) {
        unsigned old = ring[i];
        if (semaphore_destroy(mach_task_self_, ring[i]) || !semaphore_signal(old) || !semaphore_destroy(mach_task_self_, old)) fail(82);
    }
    // 37 while it waited, or the error of a dead name if it came late.
    if (pthread_join(thread, &result) || !result) fail(83);
    if (semaphore_create(mach_task_self_, &ring[0], 0, -1) != 4 || semaphore_create(mach_task_self_, &ring[0], 1, 0) != 4 || !semaphore_wait(0)) fail(84);
}

int mach_port_allocate(unsigned task, unsigned right, unsigned *name);
int mach_port_deallocate(unsigned task, unsigned name);
int mach_port_destroy(unsigned task, unsigned name);
int mach_port_mod_refs(unsigned task, unsigned name, unsigned right, int delta);
int mach_port_get_refs(unsigned task, unsigned name, unsigned right, unsigned *count);
int mach_port_type(unsigned task, unsigned name, unsigned *type);
int mach_port_insert_right(unsigned task, unsigned name, unsigned source, unsigned kind);
int mach_port_extract_right(unsigned task, unsigned name, unsigned kind, unsigned *result, unsigned *result_kind);
int mach_port_insert_member(unsigned task, unsigned name, unsigned set);
int mach_port_extract_member(unsigned task, unsigned name, unsigned set);
unsigned mach_thread_self(void);
enum { SEND, RECEIVE, SEND_ONCE, PORT_SET, DEAD_NAME }; // rights
enum { MOVE_SEND = 17, MOVE_SEND_ONCE, COPY_SEND, MAKE_SEND, MAKE_SEND_ONCE };
static unsigned type_of(unsigned name) {
    unsigned type = 0;
    return mach_port_type(mach_task_self_, name, &type) ? 0 : type >> 16;
}
static unsigned references(unsigned name, unsigned right) {
    unsigned count = 99;
    return mach_port_get_refs(mach_task_self_, name, right, &count) ? 98 : count;
}
// The numbers are those of mach/kern_return.h, and what xnu's ipc_right.c gives.
static void check_ports(void) {
    const unsigned self = mach_task_self_;
    unsigned port, other, once, set, dead, kind;
    if (mach_port_allocate(self, RECEIVE, &port) || !port || type_of(port) != 1 << RECEIVE) fail(85);
    if (mach_port_allocate(self, SEND, &other) != 18 || mach_port_allocate(self, 9, &other) != 18) fail(86);
    if (mach_port_allocate(0, RECEIVE, &other) != 0x10000003) fail(87);
    if (mach_port_deallocate(self, port) != 17 || references(port, RECEIVE) != 1 || references(port, SEND)) fail(88);
    if (mach_port_insert_right(self, port, port, COPY_SEND) != 17) fail(89);
    // Send rights have the name of the receive right.
    if (mach_port_extract_right(self, port, MAKE_SEND, &other, &kind) || other != port || kind != MOVE_SEND) fail(90);
    if (mach_port_insert_right(self, port, port, MAKE_SEND) || references(port, SEND) != 2) fail(91);
    if (type_of(port) != (1 << RECEIVE | 1 << SEND) || mach_port_mod_refs(self, port, SEND, -3) != 18) fail(92);
    if (mach_port_mod_refs(self, port, SEND, 0x10000) != 18 || mach_port_mod_refs(self, port, SEND, 5)) fail(93);
    if (references(port, SEND) != 7 || mach_port_mod_refs(self, port, RECEIVE, 1) != 18) fail(94);
    if (mach_port_allocate(self, RECEIVE, &other) || mach_port_insert_right(self, other, port, MAKE_SEND) != 21) fail(95);
    if (mach_port_extract_right(self, port, MAKE_SEND_ONCE, &once, &kind) || once == port || kind != MOVE_SEND_ONCE) fail(96);
    if (type_of(once) != 1 << SEND_ONCE || mach_port_insert_right(self, other, port, MAKE_SEND_ONCE) != 13) fail(97);
    // Sets, which a port can be in more than one of.
    if (mach_port_allocate(self, PORT_SET, &set) || mach_port_insert_member(self, port, set)) fail(98);
    if (mach_port_insert_member(self, port, set) != 11 || mach_port_insert_member(self, set, port) != 17) fail(99);
    if (mach_port_extract_member(self, port, set) || mach_port_extract_member(self, port, set) != 12) fail(100);
    if (mach_port_insert_member(self, port, set) || mach_port_mod_refs(self, set, PORT_SET, -1) || type_of(set)) fail(101);
    // Without a receiver, rights to send are dead names.
    if (mach_port_mod_refs(self, port, RECEIVE, -1) || type_of(port) != 1 << DEAD_NAME) fail(102);
    if (references(port, DEAD_NAME) != 7 || type_of(once) != 1 << DEAD_NAME || mach_port_deallocate(self, once)) fail(103);
    if (mach_port_extract_right(self, port, COPY_SEND, &other, &kind) != 17) fail(104);
    if (mach_port_mod_refs(self, port, DEAD_NAME, -7) || mach_port_deallocate(self, port) != 15) fail(105);
    if (mach_port_allocate(self, DEAD_NAME, &dead) || dead == port || mach_port_destroy(self, dead)) fail(106);
    if (mach_port_destroy(self, other) || type_of(other) || mach_port_mod_refs(self, other, RECEIVE, -1) != 15) fail(107);
    // No port, and names that others give out.
    if (mach_port_deallocate(self, 0) || mach_port_deallocate(self, ~0u) || type_of(~0u) != 1 << DEAD_NAME) fail(108);
    if (mach_port_mod_refs(self, 0, RECEIVE, -1) != 15 || mach_port_deallocate(self, 7) != 15) fail(109);
    if (mach_port_deallocate(self, mach_thread_self()) || type_of(self) != 1 << SEND) fail(110);
    // The first thread has a port of its own.
    if (mach_thread_self() == self || !mach_port_mod_refs(self, mach_thread_self(), RECEIVE, -1)) fail(113);
    // More than the table has at first.
    static unsigned many[1000];
    for (int i = 0; i < 1000; i++) {
        if (mach_port_allocate(self, RECEIVE, &many[i]) || (i && many[i] == many[i - 1])) fail(111);
    }
    for (int i = 0; i < 1000; i++) {
        if (mach_port_mod_refs(self, many[i], RECEIVE, -1)) fail(112);
    }
}

static int finished;
static void *finish(void *argument) {
    char stack[8000];
    stack[(long)argument] = 1;
    __atomic_add_fetch(&finished, stack[(long)argument], __ATOMIC_SEQ_CST);
    return NULL;
}
static void check_many(void) {
    pthread_attr_t attributes;
    pthread_attr_init(&attributes);
    pthread_attr_setdetachstate(&attributes, PTHREAD_CREATE_DETACHED);
    pthread_attr_setstacksize(&attributes, 65536);
    for (long i = 0; i < 200; i++) {
        pthread_t thread;
        if (pthread_create(&thread, i % 2 ? &attributes : NULL, finish, (void *)i)) fail(70);
        if (i % 2 == 0 && pthread_detach(thread)) fail(71);
    }
    for (int i = 0; i < 5000 && __atomic_load_n(&finished, __ATOMIC_SEQ_CST) < 200; i++) usleep(1000);
    if (finished != 200) fail(72);
}

void *getpwuid(unsigned id);
static void *look_up_users(void *argument) {
    // Each thread has a result of its own.
    for (int i = 0; i < 100; i++) {
        if (!getpwuid(0)) fail(123);
    }
    return (char *)argument + 100;
}
static void *print_lines(void *argument) {
    for (int i = 0; i < 50; i++) printf("line %s of a thread\n", "whole");
    return (char *)argument + 100;
}

// Wait in every way that the end of the process has to interrupt.
static void *wait_forever(void *argument) {
    int unused[2];
    char byte;
    switch ((long)argument) {
    case 0: pipe(unused); read(unused[0], &byte, 1); break;
    case 1: getchar(); break;
    case 2: sleep_long: usleep(100000000); goto sleep_long;
    default: pthread_mutex_lock(&mutex); for (;;) pthread_cond_wait(&condition, &mutex);
    }
    fail(80);
    return NULL;
}
static void *spin(void *argument) {
    for (;;) __asm__ volatile("" : : "r"(argument));
}
static void *end_process(void *argument) {
    usleep(10000);
    exit((int)(long)argument);
}
static void *finish_late(void *argument) {
    usleep(10000);
    printf("last thread\n");
    return argument;
}

#ifndef REAL_HEADERS
int thread_suspend(unsigned), thread_resume(unsigned);
int thread_get_state(unsigned, int, unsigned *, unsigned *);
static unsigned ticks, stop;
static void *spin_until_stopped(void *unused) {
    (void)unused;
    while (!__atomic_load_n(&stop, __ATOMIC_ACQUIRE)) __atomic_add_fetch(&ticks, 1, __ATOMIC_RELEASE);
    return NULL;
}
static unsigned progress(void) { return __atomic_load_n(&ticks, __ATOMIC_ACQUIRE); }
static void *give_port(void *unused) {
    (void)unused;
    return (void *)(long)mach_thread_self();
}
static int check_suspend(void) {
    pthread_t worker;
    if (pthread_create(&worker, NULL, spin_until_stopped, NULL)) return 91;
    while (!progress()) sched_yield();
    unsigned port = pthread_mach_thread_np(worker);
    if (!port || port == pthread_mach_thread_np(pthread_self()) || thread_suspend(port) || thread_suspend(port)) return 92;
    unsigned before = progress(), state[133] = {0}, count = 67;
    if (thread_get_state(port, 6, state, &count) != 4 || count != 67) return 93;
    count = 132;
    state[68] = 123;
    if (thread_get_state(port, 6, state, &count) || count != 68 || state[68] != 123 ||
        !(state[62] | state[63]) || !(state[64] | state[65])) return 94;
    count = 132;
    state[132] = 456;
    if (thread_get_state(port, 17, state, &count) || count != 132 || state[132] != 456) return 95;
    if (thread_resume(port)) return 96;
    usleep(1000);
    if (progress() != before || thread_resume(port) || thread_resume(port) != 5) return 97;
    while (progress() == before) sched_yield();
    __atomic_store_n(&stop, 1, __ATOMIC_RELEASE);
    // The port is gone when pthread_join returns, not a moment later.
    if (pthread_join(worker, NULL) || !thread_suspend(port)) return 120;
    for (int i = 0; i < 300; i++) {
        void *last;
        if (pthread_create(&worker, NULL, give_port, NULL) || pthread_join(worker, &last)) return 121;
        if (!last || !thread_suspend((unsigned)(long)last)) return 122;
    }
    return 0;
}
int pthread_kill(pthread_t, int), pthread_getname_np(pthread_t, char *, size_t), pthread_setname_np(const char *);
int pthread_threadid_np(pthread_t, unsigned long long *);
size_t pthread_get_stacksize_np(pthread_t);
void *pthread_get_stackaddr_np(pthread_t);
static pthread_t named;
static void *look_at_creator(void *unused) {
    (void)unused;
    char name[4];
    unsigned long long id = 0;
    if (pthread_getname_np(named, name, sizeof name) || strcmp(name, "mai")) return "name";
    if (pthread_threadid_np(named, &id) || !id || !pthread_mach_thread_np(named) || pthread_kill(named, 0)) return "id";
    return NULL;
}
// Programs ask about NULL and about threads that have ended. The results are those of
// libpthread's pthread.c.
static int check_handles(void) {
    named = pthread_self();
    pthread_setname_np("main thread");
    pthread_t ended;
    void *wrong;
    if (pthread_create(&ended, NULL, look_at_creator, NULL) || pthread_join(ended, &wrong) || wrong) return 99;
    pthread_t handles[] = {NULL, ended};
    for (int i = 0; i < 2; i++) {
        char name[8] = "same";
        unsigned long long id = 0;
        if (pthread_getname_np(handles[i], name, sizeof name) != ESRCH || strcmp(name, "same")) return 100;
        if (pthread_mach_thread_np(handles[i]) || pthread_kill(handles[i], 0) != ESRCH) return 101;
        if (pthread_get_stackaddr_np(handles[i]) != (void *)ESRCH) return 102;
        if (pthread_get_stacksize_np(handles[i]) != (i ? 512 * 1024 : ESRCH)) return 103;
        if (pthread_threadid_np(handles[i], &id) != (i ? ESRCH : 0) || !id == !i) return 104;
    }
    return pthread_kill(named, 33) == EINVAL ? 0 : 105;
}
// Tail calls make the incoming carry flag independent of the compiler.
__attribute__((naked)) static unsigned with_carry(void) {
    __asm__("cmp xzr, xzr\n b _mach_thread_self");
}
__attribute__((naked)) static unsigned without_carry(void) {
    __asm__("mov x9, #1\n cmp xzr, x9\n b _mach_thread_self");
}
#endif

int main(int argc, char **argv) {
#ifndef REAL_HEADERS
    unsigned port = pthread_mach_thread_np(pthread_self());
    errno = EBUSY;
    if (!port || port == ~0u || with_carry() != port || without_carry() != port || errno != EBUSY) return 90;
    int mach_error = check_suspend();
    if (!mach_error) mach_error = check_handles();
    if (mach_error) return mach_error;
#endif
    run_all(use_own_variables);
    if (counted != 5) fail(13);
    check_inherited();
    run_all(count_up);
    if (total != 20000 * THREADS || locked_total != total) fail(25);
    check_mutex_rules();
    run_all(use_queue);
    for (int i = 0; i < 1000; i++) {
        if (received[i] != 1) fail(32);
    }
    check_destroy();
    check_timeout();
    run_all(use_pair);
    if (pair[0] != 500 * THREADS) fail(33);
    if (pthread_key_create(&key, destroy)) fail(43);
    check_slots();
    run_all(use_key);
    if (destroyed != 10) fail(44);
    pthread_key_delete(key);
    check_semaphores();
    check_ports();
    run_all(use_memory);
    check_replace();
    run_all(use_streams);
    check_pipe();
    check_many();
    run_all(look_up_users);
    run_all(print_lines);
    if (failed) return failed;

    if (argc < 2) return 42;
    pthread_t thread;
    if (!strcmp(argv[1], "last")) { // the process ends with its last thread
        pthread_create(&thread, NULL, finish_late, NULL);
        pthread_exit(NULL);
    }
    for (long i = 0; i < 4; i++) pthread_create(&thread, NULL, wait_forever, (void *)i);
    pthread_create(&thread, NULL, spin, NULL);
    if (!strcmp(argv[1], "thread")) { // another thread calls exit
        pthread_create(&thread, NULL, end_process, (void *)43);
        wait_forever((void *)3);
    }
    usleep(10000);
    return 42;
}
