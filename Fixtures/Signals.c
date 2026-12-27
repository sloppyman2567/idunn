// Signals: handlers, masks, waits that they interrupt, faults and jumps.
// Returns 42, or the number of the check that failed. The first argument
// chooses a signal that ends the program instead.
//
// With -DREAL_HEADERS it uses the system's headers, like Fixtures/Threads.c.
#ifdef REAL_HEADERS
#define _GNU_SOURCE
#include <errno.h>
#include <pthread.h>
#include <setjmp.h>
#include <signal.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/time.h>
#include <time.h>
#include <unistd.h>
#else
typedef struct thread *pthread_t;
typedef struct { long signature; char data[56]; } pthread_mutex_t;
typedef struct { long signature; char data[40]; } pthread_cond_t;
typedef unsigned long size_t;
typedef unsigned sigset_t;
typedef int sigjmp_buf[49];
typedef struct {
    int si_signo, si_errno, si_code, si_pid, si_uid, si_status;
    void *si_addr;
    char rest[72];
} siginfo_t;
struct sigaction {
    union {
        void (*sa_handler)(int);
        void (*sa_sigaction)(int, siginfo_t *, void *);
    };
    sigset_t sa_mask;
    int sa_flags;
};
typedef struct { void *ss_sp; size_t ss_size; int ss_flags; } stack_t;
struct timespec { long tv_sec, tv_nsec; };
struct timeval { long tv_sec; int tv_usec; };
struct itimerval { struct timeval it_interval, it_value; };
#define PTHREAD_MUTEX_INITIALIZER {0x32AAABA7, {0}}
#define PTHREAD_COND_INITIALIZER {0x3CB0B1BB, {0}}
#define SIG_DFL ((void (*)(int))0)
#define SIG_IGN ((void (*)(int))1)
enum { SIGINT = 2, SIGABRT = 6, SIGBUS = 10, SIGSEGV = 11, SIGPIPE = 13, SIGALRM = 14, SIGTERM = 15 };
enum { SIGCHLD = 20, SIGUSR1 = 30, SIGUSR2 = 31 };
enum { SA_ONSTACK = 1, SA_RESTART = 2, SA_RESETHAND = 4, SA_NODEFER = 0x10, SA_SIGINFO = 0x40 };
enum { SIG_BLOCK = 1, SIG_UNBLOCK = 2, SIG_SETMASK = 3, SS_ONSTACK = 1, ITIMER_REAL = 0 };
enum { EINTR = 4, EPIPE = 32, PROT_READ = 1, PROT_WRITE = 2, MAP_PRIVATE = 2, MAP_ANON = 0x1000 };
#define NULL ((void *)0)
int sigaction(int, const struct sigaction *, struct sigaction *), raise(int), kill(int, int);
void (*signal(int, void (*)(int)))(int);
int sigprocmask(int, const sigset_t *, sigset_t *), pthread_sigmask(int, const sigset_t *, sigset_t *);
int sigpending(sigset_t *), sigsuspend(const sigset_t *), sigwait(const sigset_t *, int *), pause(void);
int sigemptyset(sigset_t *), sigaddset(sigset_t *, int), sigismember(const sigset_t *, int);
int sigaltstack(const stack_t *, stack_t *), setitimer(int, const struct itimerval *, struct itimerval *);
int sigsetjmp(sigjmp_buf, int) __attribute__((returns_twice));
void siglongjmp(sigjmp_buf, int) __attribute__((noreturn)), abort(void) __attribute__((noreturn));
int pthread_create(pthread_t *, const void *, void *(*)(void *), void *), pthread_join(pthread_t, void **);
int pthread_kill(pthread_t, int);
int pthread_mutex_lock(pthread_mutex_t *), pthread_mutex_unlock(pthread_mutex_t *);
int pthread_cond_wait(pthread_cond_t *, pthread_mutex_t *), pthread_cond_signal(pthread_cond_t *);
int nanosleep(const struct timespec *, struct timespec *), usleep(unsigned), getpid(void);
unsigned alarm(unsigned);
int pipe(int *), close(int), mprotect(void *, size_t, int), strcmp(const char *, const char *);
long read(int, void *, size_t), write(int, const void *, size_t);
void *mmap(void *, size_t, int, int, int, long);
int *__error(void);
void *memset(void *, int, size_t);
#define errno (*__error())
#endif

#define PAGE 16384

static volatile int calls, inside, failed;
static void fail(int number) {
    if (!failed) failed = number;
}

static void count(int signal) {
    (void)signal;
    calls++;
}

static void set(int signal, void (*handler)(int), int flags) {
    struct sigaction action;
    memset(&action, 0, sizeof action);
    action.sa_handler = handler;
    action.sa_flags = flags;
    if (sigaction(signal, &action, NULL)) fail(1);
}

static int is_blocked(int signal) {
    sigset_t mask;
    sigprocmask(SIG_BLOCK, NULL, &mask);
    return sigismember(&mask, signal);
}

static sigset_t only(int signal) {
    sigset_t mask;
    sigemptyset(&mask);
    sigaddset(&mask, signal);
    return mask;
}

// A handler and its mask.

static void look(int signal, siginfo_t *info, void *context) {
    if (signal != SIGUSR1 || info->si_signo != SIGUSR1 || !context) fail(10);
    if (!is_blocked(SIGUSR1) || !is_blocked(SIGUSR2) || is_blocked(SIGTERM)) fail(11);
    errno = 77;
    calls++;
}

static void nest(int signal) {
    if (++inside < 3) raise(signal); // SA_NODEFER lets it in again
    inside--;
    calls++;
}

static void check_handlers(void) {
    struct sigaction action, old;
    memset(&action, 0, sizeof action);
    action.sa_sigaction = look;
    action.sa_mask = only(SIGUSR2);
    action.sa_flags = SA_SIGINFO;
    sigaction(SIGUSR1, &action, NULL);
    sigaction(SIGUSR1, NULL, &old);
    if (old.sa_sigaction != look || !sigismember(&old.sa_mask, SIGUSR2)) fail(12);
    calls = 0;
    if (raise(SIGUSR1) || calls != 1 || is_blocked(SIGUSR1) || is_blocked(SIGUSR2)) fail(13);
    if (kill(getpid(), SIGUSR1) || calls != 2) fail(14);

    set(SIGUSR1, nest, SA_NODEFER);
    calls = 0;
    raise(SIGUSR1);
    if (calls != 3) fail(15);

    set(SIGUSR1, count, SA_RESETHAND);
    raise(SIGUSR1);
    sigaction(SIGUSR1, NULL, &old);
    if (calls != 4 || old.sa_handler != SIG_DFL) fail(16);
    raise(SIGCHLD); // does nothing by default
}

static void check_mask(void) {
    sigset_t mask = only(SIGUSR1), none, pending;
    sigemptyset(&none);
    set(SIGUSR1, count, 0);
    calls = 0;
    sigprocmask(SIG_BLOCK, &mask, NULL);
    raise(SIGUSR1);
    kill(getpid(), SIGUSR1);
    sigpending(&pending);
    if (calls || !sigismember(&pending, SIGUSR1)) fail(20);
    // Waits with another mask, and has the old one afterwards.
    errno = 0;
    if (sigsuspend(&none) != -1 || errno != EINTR || !calls || !is_blocked(SIGUSR1)) fail(21);
    sigprocmask(SIG_UNBLOCK, &mask, NULL);
    sigpending(&pending);
    if (calls > 2 || sigismember(&pending, SIGUSR1)) fail(22);
    // Ignoring a signal also forgets it.
    calls = 0;
    sigprocmask(SIG_BLOCK, &mask, NULL);
    raise(SIGUSR1);
    signal(SIGUSR1, SIG_IGN);
    signal(SIGUSR1, count);
    sigprocmask(SIG_UNBLOCK, &mask, NULL);
    if (calls) fail(23);
}

// Calls that wait.

static int ends[2];
static pthread_t main_thread;

static void *signal_then_write(void *argument) {
    usleep(20000);
    pthread_kill(main_thread, SIGUSR1);
    usleep(20000);
    write(ends[1], "x", 1);
    return argument;
}

static void check_waits(void) {
    pthread_t thread;
    char byte = 0;
    pipe(ends);
    for (int restart = 0; restart < 2; restart++) {
        set(SIGUSR1, count, restart ? SA_RESTART : 0);
        calls = 0;
        pthread_create(&thread, NULL, signal_then_write, NULL);
        long size = read(ends[0], &byte, 1);
        if (restart ? size != 1 : size != -1 || errno != EINTR) fail(30 + restart);
        if (calls != 1) fail(32);
        pthread_join(thread, NULL);
        if (!restart) read(ends[0], &byte, 1);
    }
    struct timespec time = {5, 0}, rest = {0, 0};
    pthread_create(&thread, NULL, signal_then_write, NULL);
    if (nanosleep(&time, &rest) != -1 || errno != EINTR || rest.tv_sec != 4) fail(33);
    pthread_join(thread, NULL);
    set(SIGALRM, count, 0);
    calls = 0;
    struct itimerval timer = {{0, 0}, {0, 10000}};
    setitimer(ITIMER_REAL, &timer, NULL);
    if (pause() != -1 || errno != EINTR || calls != 1) fail(34);
    if (alarm(100) != 0 || alarm(0) != 100) fail(35);
    signal(SIGPIPE, SIG_IGN);
    close(ends[0]);
    if (write(ends[1], "x", 1) != -1 || errno != EPIPE) fail(36);
    close(ends[1]);
}

// Threads.

static pthread_mutex_t mutex = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t condition = PTHREAD_COND_INITIALIZER;
static volatile int ready, stop;

static void note_thread(int signal) {
    (void)signal;
    __atomic_store_n(&stop, 1, __ATOMIC_SEQ_CST);
}
static void *spin(void *argument) {
    __atomic_store_n(&ready, 1, __ATOMIC_SEQ_CST);
    while (!__atomic_load_n(&stop, __ATOMIC_SEQ_CST)) {}
    return argument;
}
static void *wait_condition(void *argument) {
    pthread_mutex_lock(&mutex);
    ready = 1;
    while (ready == 1) pthread_cond_wait(&condition, &mutex);
    pthread_mutex_unlock(&mutex);
    return argument;
}
static void *take_signals(void *argument) {
    sigset_t mask = only(SIGUSR2);
    int signal = 0;
    for (int i = 0; i < 3; i++) {
        if (sigwait(&mask, &signal) || signal != SIGUSR2) fail(40);
        __atomic_add_fetch(&ready, 1, __ATOMIC_SEQ_CST);
    }
    return argument;
}
static void wait_until_ready(int value) {
    while (__atomic_load_n(&ready, __ATOMIC_SEQ_CST) != value) usleep(100);
}

static void check_threads(void) {
    pthread_t thread;
    set(SIGUSR1, note_thread, 0);
    ready = 0;
    pthread_create(&thread, NULL, spin, NULL);
    wait_until_ready(1);
    if (pthread_kill(thread, SIGUSR1)) fail(41);
    pthread_join(thread, NULL);

    // A signal must not lose the wake that a condition waits for.
    set(SIGUSR1, count, 0);
    ready = 0;
    pthread_create(&thread, NULL, wait_condition, NULL);
    for (;;) {
        pthread_mutex_lock(&mutex);
        int waits = ready;
        pthread_mutex_unlock(&mutex);
        if (waits) break;
    }
    for (int i = 0; i < 20; i++) pthread_kill(thread, SIGUSR1);
    pthread_mutex_lock(&mutex);
    ready = 2;
    pthread_cond_signal(&condition);
    pthread_mutex_unlock(&mutex);
    pthread_join(thread, NULL);

    sigset_t mask = only(SIGUSR2);
    pthread_sigmask(SIG_BLOCK, &mask, NULL);
    ready = 0;
    pthread_create(&thread, NULL, take_signals, NULL);
    for (int i = 1; i <= 3; i++) {
        kill(getpid(), SIGUSR2);
        wait_until_ready(i);
    }
    pthread_join(thread, NULL);
    pthread_sigmask(SIG_UNBLOCK, &mask, NULL);
}

// Faults.

static sigjmp_buf jump;
static volatile char *page;
static stack_t stack;

static void jump_out(int signal, siginfo_t *info, void *context) {
    (void)context;
    if (info->si_addr != (void *)0x1230) fail(50);
    siglongjmp(jump, signal);
}
static void open_page(int signal, siginfo_t *info, void *context) {
    (void)signal;
    (void)context;
    if (info->si_addr != (void *)(page + 100)) fail(51);
    mprotect((void *)page, PAGE, PROT_READ | PROT_WRITE);
    calls++;
}
static void overflow(int signal, siginfo_t *info, void *context) {
    char here;
    (void)info;
    (void)context;
    if (&here < (char *)stack.ss_sp || &here > (char *)stack.ss_sp + stack.ss_size) fail(52);
    siglongjmp(jump, signal);
}
static __attribute__((noinline)) int recurse(volatile char *before) {
    volatile char large[4096];
    large[0] = before ? before[0] : 1;
    if (large[0] == 2) return 0; // never
    return recurse(large) + large[0];
}

static void check_faults(void) {
    struct sigaction action;
    memset(&action, 0, sizeof action);
    action.sa_flags = SA_SIGINFO;
    action.sa_sigaction = jump_out;
    sigaction(SIGSEGV, &action, NULL);
    for (int i = 0; i < 3; i++) {
        volatile double kept = 1.5 * i;
        int signal = sigsetjmp(jump, 1);
        if (!signal) *(volatile int *)0x1230 = 1;
        if (signal != SIGSEGV || kept != 1.5 * i || is_blocked(SIGSEGV)) fail(53);
    }

    page = mmap(NULL, PAGE, PROT_READ, MAP_PRIVATE | MAP_ANON, -1, 0);
    action.sa_sigaction = open_page;
    sigaction(SIGBUS, &action, NULL);
    sigaction(SIGSEGV, &action, NULL); // Linux
    calls = 0;
    page[100] = 7; // runs again after the handler
    if (page[100] != 7 || calls != 1) fail(54);

    // The handler needs another stack when this one is full.
    stack.ss_size = 8 * PAGE;
    stack.ss_sp = mmap(NULL, stack.ss_size, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON, -1, 0);
    if (sigaltstack(&stack, NULL)) fail(55);
    action.sa_sigaction = overflow;
    action.sa_flags = SA_SIGINFO | SA_ONSTACK;
    sigaction(SIGBUS, &action, NULL);
    sigaction(SIGSEGV, &action, NULL);
    for (int i = 0; i < 2; i++) {
        if (!sigsetjmp(jump, 1)) recurse(NULL);
        stack_t now;
        sigaltstack(NULL, &now);
        if (now.ss_flags & SS_ONSTACK) fail(56);
    }
    signal(SIGBUS, SIG_DFL);
    signal(SIGSEGV, SIG_DFL);
}

// A fast timer must not change what the code between its signals computes.

static void disturb(int signal) {
    (void)signal;
    volatile double x = 3.0;
    for (int i = 0; i < 10; i++) x = x * 1.1 + i;
    calls++;
}

static double compute(unsigned *hash) {
    double sum = 0;
    unsigned state = 1;
    for (int i = 1; i < 300000; i++) {
        state = state * 1103515245 + 12345;
        sum += (double)(state >> 8) / i;
        *hash = (*hash ^ state) * 16777619;
        if (state & 1) sum -= 1;
    }
    return sum;
}

static void check_timer(void) {
    unsigned expected = 0;
    double sum = compute(&expected);
    set(SIGALRM, disturb, SA_RESTART);
    struct itimerval timer = {{0, 200}, {0, 200}}, off = {{0, 0}, {0, 0}};
    calls = 0;
    setitimer(ITIMER_REAL, &timer, NULL);
    for (int i = 0; i < 20; i++) {
        unsigned hash = 0;
        if (compute(&hash) != sum || hash != expected) fail(60);
    }
    for (int i = 0; i < 1000 && calls < 5; i++) usleep(1000);
    setitimer(ITIMER_REAL, &off, NULL);
    if (calls < 5) fail(61);
}

static void say(int signal) {
    (void)signal;
    write(1, "handled\n", 8);
}

int main(int argc, char **argv) {
    main_thread = 0;
#ifdef REAL_HEADERS
    main_thread = pthread_self();
#else
    pthread_t pthread_self(void);
    main_thread = pthread_self();
#endif
    if (argc > 1) {
        const char *ending = argv[1];
        if (!strcmp(ending, "term")) raise(SIGTERM);
        if (!strcmp(ending, "alarm")) {
            alarm(1);
            for (;;) pause();
        }
        if (!strcmp(ending, "abort")) {
            signal(SIGABRT, say);
            abort();
        }
        if (!strcmp(ending, "pipe")) {
            pipe(ends);
            close(ends[0]);
            write(ends[1], "x", 1);
        }
        if (!strcmp(ending, "wait")) { // for a signal from outside
            signal(SIGINT, say);
            write(1, "ready\n", 6);
            pause();
            signal(SIGINT, SIG_DFL);
            write(1, "again\n", 6);
            for (;;) {}
        }
        return 1;
    }
    check_handlers();
    check_mask();
    check_waits();
    check_threads();
    check_faults();
    check_timer();
    return failed ? failed : 42;
}
