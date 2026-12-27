// Signals, and jumps out of their handlers. The kernel side is
// Source/Signals.rs.
#include "Thread.h"

// A handler without SA_SIGINFO only looks at the first argument.
typedef void handler(int signal, void *info, void *context);
struct action {
    handler *handler;
    uint32_t mask;
    int flags;
};
struct kernel_action {
    handler *handler;
    void (*trampoline)(handler *, int, int, void *, void *, void *);
    uint32_t mask;
    int flags;
};
enum { SIGNAL_COUNT = 32, SA_RESTART = 2, SA_SIGINFO = 0x40, SIGALRM = 14, SIGCHLD = 20 };
#define SIG_ERR ((handler *)-1)

int kernel_sigaction(int signal, const void *new, void *old);
void kernel_sigreturn(void *context, int style, void *token);
int pthread_kill(struct thread *thread, int signal);
int sigsuspend(const uint32_t *mask);
int setitimer(int which, const void *new, void *old);

// The kernel starts a handler here, on a frame that sigreturn takes back.
static void trampoline(handler *function, int style, int signal, void *info, void *context,
                       void *token) {
    int saved = errno;
    function(signal, info, context);
    errno = saved;
    kernel_sigreturn(context, style, token);
    __builtin_trap();
}

EXPORT int sigaction(int signal, const struct action *restrict new, struct action *restrict old) {
    if (!new) return kernel_sigaction(signal, NULL, old);
    struct kernel_action action = {new->handler, trampoline, new->mask, new->flags};
    return kernel_sigaction(signal, &action, old);
}

static uint32_t interrupting; // siginterrupt

EXPORT handler *signal(int number, handler *function) {
    struct action new = {.handler = function}, old;
    if (number > 0 && number < SIGNAL_COUNT && !(interrupting >> (number - 1) & 1)) {
        new.flags = SA_RESTART;
    }
    return sigaction(number, &new, &old) ? SIG_ERR : old.handler;
}

EXPORT handler *bsd_signal(int number, handler *function) { return signal(number, function); }

EXPORT int siginterrupt(int number, int interrupt) {
    struct action action;
    if (sigaction(number, NULL, &action)) return -1;
    if (interrupt) {
        interrupting |= 1u << (number - 1);
        action.flags &= ~SA_RESTART;
    } else {
        interrupting &= ~(1u << (number - 1));
        action.flags |= SA_RESTART;
    }
    return sigaction(number, &action, NULL);
}

EXPORT int raise(int signal) {
    int error = pthread_kill(current_thread(), signal);
    if (!error) return 0;
    errno = error;
    return -1;
}

// Sets. The macOS headers have macros with the same names.
EXPORT int sigemptyset(uint32_t *set) {
    *set = 0;
    return 0;
}
EXPORT int sigfillset(uint32_t *set) {
    *set = ~0u;
    return 0;
}
static int is_signal(int signal) {
    if (signal > 0 && signal <= SIGNAL_COUNT) return 1;
    errno = EINVAL;
    return 0;
}
EXPORT int sigaddset(uint32_t *set, int signal) {
    if (!is_signal(signal)) return -1;
    *set |= 1u << (signal - 1);
    return 0;
}
EXPORT int sigdelset(uint32_t *set, int signal) {
    if (!is_signal(signal)) return -1;
    *set &= ~(1u << (signal - 1));
    return 0;
}
EXPORT int sigismember(const uint32_t *set, int signal) {
    return is_signal(signal) ? *set >> (signal - 1) & 1 : -1;
}

EXPORT int pause(void) {
    uint32_t mask;
    sigprocmask(1, NULL, &mask);
    return sigsuspend(&mask);
}

// The real-time timer sends SIGALRM. Times are {interval, value}, each a
// struct timeval.
EXPORT unsigned alarm(unsigned seconds) {
    long new[4] = {0, 0, seconds, 0}, old[4];
    if (setitimer(0, new, old)) return 0;
    // Part of a second counts, because 0 means that no alarm was set.
    return (unsigned)old[2] + ((int)old[3] != 0);
}
EXPORT unsigned ualarm(unsigned microseconds, unsigned interval) {
    long new[4] = {interval / 1000000, interval % 1000000, microseconds / 1000000,
                   microseconds % 1000000};
    long old[4];
    if (setitimer(0, new, old)) return 0;
    return (unsigned)old[2] * 1000000 + (unsigned)(int)old[3];
}

EXPORT const char *const sys_siglist[SIGNAL_COUNT] = {
    "Signal 0", "Hangup", "Interrupt", "Quit", "Illegal instruction", "Trace/BPT trap",
    "Abort trap", "EMT trap", "Floating point exception", "Killed", "Bus error",
    "Segmentation fault", "Bad system call", "Broken pipe", "Alarm clock", "Terminated",
    "Urgent I/O condition", "Suspended (signal)", "Suspended", "Continued", "Child exited",
    "Stopped (tty input)", "Stopped (tty output)", "I/O possible", "Cputime limit exceeded",
    "Filesize limit exceeded", "Virtual timer expired", "Profiling timer expired",
    "Window size changes", "Information request", "User defined signal 1",
    "User defined signal 2",
};
EXPORT const char *const sys_signame[SIGNAL_COUNT] = {
    "Signal 0", "hup", "int", "quit", "ill", "trap", "abrt", "emt", "fpe", "kill", "bus",
    "segv", "sys", "pipe", "alrm", "term", "urg", "stop", "tstp", "cont", "chld", "ttin", "ttou",
    "io", "xcpu", "xfsz", "vtalrm", "prof", "winch", "info", "usr1", "usr2",
};

EXPORT char *strsignal(int signal) {
    static char text[32];
    if (signal > 0 && signal < SIGNAL_COUNT) return (char *)sys_siglist[signal];
    snprintf(text, sizeof text, "Unknown signal: %d", signal);
    return text;
}
EXPORT void psignal(unsigned signal, const char *name) {
    if (name && *name) fprintf(__stderrp, "%s: ", name);
    fprintf(__stderrp, "%s\n", strsignal((int)signal));
}

// setjmp saves the registers that a function must keep, and the signal mask.
// jmp_buf has room for 48 ints: x19 to x30 and sp, d8 to d15, and at 168 the
// mask, at 172 whether there is one.
#define SAVE                                                                                       \
    "stp x19, x20, [x0]\n\tstp x21, x22, [x0, #16]\n\tstp x23, x24, [x0, #32]\n\t"                 \
    "stp x25, x26, [x0, #48]\n\tstp x27, x28, [x0, #64]\n\tstp x29, x30, [x0, #80]\n\t"            \
    "mov x2, sp\n\tstr x2, [x0, #96]\n\t"                                                          \
    "stp d8, d9, [x0, #104]\n\tstp d10, d11, [x0, #120]\n\tstp d12, d13, [x0, #136]\n\t"           \
    "stp d14, d15, [x0, #152]\n\t"

EXPORT __attribute__((naked, returns_twice)) int _setjmp(int *buffer) {
    __asm__(SAVE "str xzr, [x0, #168]\n\tmov w0, #0\n\tret");
}

__attribute__((used)) static void save_mask(int *buffer) {
    sigprocmask(1, NULL, (uint32_t *)&buffer[42]);
    buffer[43] = 1;
}

EXPORT __attribute__((naked, returns_twice)) int setjmp(int *buffer) {
    __asm__(SAVE "stp x29, x30, [sp, #-16]!\n\t"
                 "bl _save_mask\n\t"
                 "ldp x29, x30, [sp], #16\n\tmov w0, #0\n\tret");
}

EXPORT __attribute__((naked, returns_twice)) int sigsetjmp(int *buffer, int with_mask) {
    __asm__("cbz w1, 1f\n\tb _setjmp\n\t1: b __setjmp");
}

static __attribute__((naked, noreturn)) void jump(int *buffer, int value) {
    __asm__("ldp x19, x20, [x0]\n\tldp x21, x22, [x0, #16]\n\tldp x23, x24, [x0, #32]\n\t"
            "ldp x25, x26, [x0, #48]\n\tldp x27, x28, [x0, #64]\n\tldp x29, x30, [x0, #80]\n\t"
            "ldr x2, [x0, #96]\n\tmov sp, x2\n\t"
            "ldp d8, d9, [x0, #104]\n\tldp d10, d11, [x0, #120]\n\tldp d12, d13, [x0, #136]\n\t"
            "ldp d14, d15, [x0, #152]\n\t"
            "cmp w1, #0\n\tcsinc w0, w1, wzr, ne\n\tret");
}

EXPORT NORETURN void _longjmp(int *buffer, int value) { jump(buffer, value); }

EXPORT NORETURN void longjmp(int *buffer, int value) {
    if (buffer[43]) {
        // A jump out of a handler also leaves the signal stack.
        void *here = __builtin_frame_address(0);
        struct {
            char *address;
            size_t size;
            long flags;
        } stack;
        int sigaltstack(const void *new, void *old);
        char *target = *(char **)&buffer[24];
        if (sigaltstack(NULL, &stack) == 0 && stack.flags & 1 && (char *)here >= stack.address &&
            (char *)here < stack.address + stack.size &&
            (target < stack.address || target > stack.address + stack.size)) {
            kernel_sigreturn(NULL, (int)0x80000000, NULL); // UC_RESET_ALT_STACK
        }
        sigprocmask(3, (uint32_t *)&buffer[42], NULL);
    }
    jump(buffer, value);
}
EXPORT NORETURN void siglongjmp(int *buffer, int value) { longjmp(buffer, value); }
