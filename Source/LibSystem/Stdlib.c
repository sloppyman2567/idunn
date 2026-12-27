// Process start and end, number parsing, sorting, random numbers.
#include "Thread.h"

// Set by the loader's start function call before any program code runs.
static int argument_count;
static char **argument_values;
static char **apple_values;

// Random on macOS. Idunn does not protect the guest against attacks, so
// a fixed value that catches overflows is enough.
EXPORT uintptr_t __stack_chk_guard = 0x5bd1e995c6a4a700;

__attribute__((constructor)) static void start(int argc, char **argv, char **envp, char **apple) {
    start_main_thread(); // first: errno needs it
    argument_count = argc;
    argument_values = argv;
    environ = envp;
    apple_values = apple;
    if (argc > 0 && argv[0]) setprogname(argv[0]);
    fill_rune_table();
}

EXPORT int *_NSGetArgc(void) { return &argument_count; }
EXPORT char ***_NSGetArgv(void) { return &argument_values; }
EXPORT char ***_NSGetEnviron(void) { return &environ; }

EXPORT int _NSGetExecutablePath(char *text, uint32_t *size) {
    const char key[] = "executable_path=";
    const char *path = apple_values[0];
    if (strncmp(path, key, sizeof key - 1) == 0) path += sizeof key - 1;
    size_t needed = strlen(path) + 1;
    if (*size < needed) {
        *size = (uint32_t)needed;
        return -1;
    }
    memcpy(text, path, needed);
    return 0;
}

// Functions to call at exit, the newest first.
struct exit_call {
    struct exit_call *next;
    void (*function)(void *);
    void *argument;
    void *image; // the Mach-O header of the image that registered it
};
static struct exit_call *exit_calls;
struct lock exit_lock;

EXPORT int __cxa_atexit(void (*function)(void *), void *argument, void *image) {
    struct exit_call *call = malloc(sizeof *call);
    if (!call) return -1;
    acquire(&exit_lock);
    *call = (struct exit_call){exit_calls, function, argument, image};
    exit_calls = call;
    release(&exit_lock);
    return 0;
}

static void call_plain(void *function) { ((void (*)(void))function)(); }

EXPORT int atexit(void (*function)(void)) {
    return __cxa_atexit(call_plain, (void *)function, NULL);
}

// Run the functions of one image, or all of them for NULL. A function may
// register more, so the search starts over after each call.
EXPORT void __cxa_finalize(void *image) {
    for (;;) {
        acquire(&exit_lock);
        struct exit_call **link = &exit_calls;
        while (*link && image && (*link)->image != image) link = &(*link)->next;
        struct exit_call *call = *link;
        if (call) *link = call->next;
        release(&exit_lock);
        if (!call) return;
        void (*function)(void *) = call->function;
        void *argument = call->argument;
        free(call);
        function(argument);
    }
}

EXPORT NORETURN void exit(int status) {
    // Only one thread ends the process, though an exit function may call
    // exit again.
    static struct thread *exiting;
    struct thread *self = current_thread(), *first = NULL;
    if (!__atomic_compare_exchange_n(&exiting, &first, self, 0, __ATOMIC_ACQ_REL,
                                     __ATOMIC_ACQUIRE) &&
        first != self) {
        for (;;) sleep_for(3600, 0);
    }
    run_local_destructors();
    __cxa_finalize(NULL);
    flush_at_exit();
    _exit(status);
}

// The program may handle SIGABRT, but not go on after it.
EXPORT NORETURN void abort(void) {
    uint32_t aborting = 1u << (SIGABRT - 1);
    sigprocmask(2, &aborting, NULL); // SIG_UNBLOCK
    raise(SIGABRT);
    signal(SIGABRT, SIG_DFL);
    raise(SIGABRT);
    _exit(128 + SIGABRT);
}

EXPORT NORETURN void __stack_chk_fail(void) { abort(); }

EXPORT NORETURN void __assert_rtn(const char *function, const char *file, int line,
                                  const char *expression) {
    if (function == (const char *)-1L || !function) {
        fprintf(__stderrp, "Assertion failed: (%s), file %s, line %d.\n", expression, file, line);
    } else {
        fprintf(__stderrp, "Assertion failed: (%s), function %s, file %s, line %d.\n", expression,
                function, file, line);
    }
    abort();
}

EXPORT int abs(int value) { return value < 0 ? -value : value; }
EXPORT long labs(long value) { return value < 0 ? -value : value; }
EXPORT long long llabs(long long value) { return value < 0 ? -value : value; }

// Read an integer whose size may be up to `positive` or, after a minus sign,
// `negative`. A larger one becomes that limit with ERANGE.
static uint64_t parse_integer(const char *text, char **end, int base, uint64_t positive,
                              uint64_t negative) {
    const char *at = text;
    if (end) *end = (char *)text;
    if (base < 0 || base == 1 || base > 36) {
        errno = EINVAL;
        return 0;
    }
    while (isspace((unsigned char)*at)) at++;
    int minus = *at == '-';
    if (*at == '-' || *at == '+') at++;
    // The 0x only counts with a digit behind it.
    if ((base == 0 || base == 16) && at[0] == '0' && (at[1] | 0x20) == 'x') {
        int digit = tolower((unsigned char)at[2]);
        if (isdigit(digit) || (digit >= 'a' && digit <= 'f')) {
            at += 2;
            base = 16;
        }
    }
    if (base == 0) base = *at == '0' ? 8 : 10;

    uint64_t limit = minus ? negative : positive, value = 0;
    int overflow = 0, digits = 0;
    for (;; at++, digits++) {
        int c = tolower((unsigned char)*at);
        int digit = isdigit(c) ? c - '0' : c >= 'a' && c <= 'z' ? c - 'a' + 10 : 99;
        if (digit >= base) break;
        if (overflow || __builtin_mul_overflow(value, (uint64_t)base, &value) ||
            __builtin_add_overflow(value, (uint64_t)digit, &value) || value > limit) {
            overflow = 1;
        }
    }
    if (!digits) {
        errno = EINVAL; // as on macOS
        return 0;
    }
    if (end) *end = (char *)at;
    if (overflow) {
        errno = ERANGE;
        // An unsigned number is ULONG_MAX then, with or without the sign.
        return negative == UINT64_MAX ? UINT64_MAX : minus ? -limit : limit;
    }
    return minus ? -value : value;
}

EXPORT long strtol(const char *restrict text, char **restrict end, int base) {
    return (long)parse_integer(text, end, base, INT64_MAX, (uint64_t)INT64_MAX + 1);
}
EXPORT unsigned long strtoul(const char *restrict text, char **restrict end, int base) {
    return parse_integer(text, end, base, UINT64_MAX, UINT64_MAX);
}
EXPORT long long strtoll(const char *restrict text, char **restrict end, int base) {
    return strtol(text, end, base);
}
EXPORT unsigned long long strtoull(const char *restrict text, char **restrict end, int base) {
    return strtoul(text, end, base);
}
EXPORT intmax_t strtoimax(const char *restrict text, char **restrict end, int base) {
    return strtol(text, end, base);
}
EXPORT uintmax_t strtoumax(const char *restrict text, char **restrict end, int base) {
    return strtoul(text, end, base);
}
EXPORT long atol(const char *text) { return strtol(text, NULL, 10); }
EXPORT long long atoll(const char *text) { return strtol(text, NULL, 10); }
EXPORT int atoi(const char *text) { return (int)strtol(text, NULL, 10); }

// No call stacks yet. Programs only print them.
EXPORT int backtrace(void **addresses, int count) {
    (void)addresses;
    (void)count;
    return 0;
}
EXPORT char **backtrace_symbols(void *const *addresses, int count) {
    (void)addresses;
    (void)count;
    return calloc(1, sizeof(char *));
}

struct quotient {
    int quotient, rest;
};
struct long_quotient {
    long quotient, rest;
};
EXPORT struct quotient div(int value, int by) { return (struct quotient){value / by, value % by}; }
EXPORT struct long_quotient ldiv(long value, long by) {
    return (struct long_quotient){value / by, value % by};
}
EXPORT struct long_quotient lldiv(long value, long by) { return ldiv(value, by); }

typedef int compare(const void *, const void *);
typedef int compare_with(void *argument, const void *, const void *);

static void swap(unsigned char *left, unsigned char *right, size_t size) {
    while (size--) {
        unsigned char value = *left;
        *left++ = *right;
        *right++ = value;
    }
}

static void sift_down(unsigned char *base, size_t root, size_t count, size_t size, void *argument,
                      compare_with *order) {
    for (size_t child; (child = 2 * root + 1) < count; root = child) {
        if (child + 1 < count &&
            order(argument, base + child * size, base + (child + 1) * size) < 0) {
            child++;
        }
        if (order(argument, base + root * size, base + child * size) >= 0) return;
        swap(base + root * size, base + child * size, size);
    }
}

// Heapsort: never slow for special inputs and needs no extra memory. On macOS
// the argument comes before the function.
EXPORT void qsort_r(void *data, size_t count, size_t size, void *argument, compare_with *order) {
    unsigned char *base = data;
    for (size_t root = count / 2; root-- > 0;) {
        sift_down(base, root, count, size, argument, order);
    }
    for (size_t last = count; last-- > 1;) {
        swap(base, base + last * size, size);
        sift_down(base, 0, last, size, argument, order);
    }
}
static int compare_plain(void *order, const void *left, const void *right) {
    return ((compare *)order)(left, right);
}
EXPORT void qsort(void *data, size_t count, size_t size, compare *order) {
    qsort_r(data, count, size, (void *)order, compare_plain);
}

// A decimal number between two limits. `error` tells what is wrong with it.
EXPORT long long strtonum(const char *text, long long least, long long most, const char **error) {
    const char *problem = NULL;
    char *end;
    int saved = errno;
    errno = 0;
    long long value = strtoll(text, &end, 10);
    if (least > most || end == text || *end) {
        problem = "invalid";
    } else if ((errno == ERANGE && value < 0) || value < least) {
        problem = "too small";
    } else if (errno == ERANGE || value > most) {
        problem = "too large";
    }
    if (error) *error = problem;
    errno = !problem ? saved : *problem == 'i' ? EINVAL : ERANGE;
    return problem ? 0 : value;
}

EXPORT void *bsearch(const void *key, const void *data, size_t count, size_t size,
                     compare *order) {
    const unsigned char *base = data;
    while (count) {
        const unsigned char *middle = base + count / 2 * size;
        int side = order(key, middle);
        if (side == 0) return (void *)middle;
        if (side > 0) {
            base = middle + size;
            count--;
        }
        count /= 2;
    }
    return NULL;
}

// The "minimal standard" generator: multiply by 16807 modulo 2^31 - 1.
EXPORT int rand_r(unsigned *seed) {
    uint64_t state = *seed % 2147483647;
    if (state == 0) state = 123459876; // zero would never change
    *seed = (unsigned)(state * 16807 % 2147483647);
    return (int)*seed;
}
static unsigned random_state = 1;
EXPORT void srand(unsigned seed) { random_state = seed; }
EXPORT int rand(void) { return rand_r(&random_state); }
EXPORT void srandom(unsigned seed) { srand(seed); }
EXPORT long random(void) { return rand(); }
EXPORT void srandomdev(void) { srand(arc4random()); }

// Numbers that cannot be guessed.
EXPORT void arc4random_buf(void *buffer, size_t size) {
    enum { MOST = 256 }; // for one call of getentropy
    for (unsigned char *at = buffer; size;) {
        size_t part = size < MOST ? size : MOST;
        if (getentropy(at, part)) abort();
        at += part;
        size -= part;
    }
}
EXPORT uint32_t arc4random(void) {
    uint32_t value;
    arc4random_buf(&value, sizeof value);
    return value;
}
EXPORT uint32_t arc4random_uniform(uint32_t limit) {
    if (limit < 2) return 0;
    uint32_t uneven = -limit % limit, value; // these would come too often
    do value = arc4random();
    while (value < uneven);
    return value % limit;
}

// Older programs name this function for binding at the first call. The loader
// binds everything before the start, so nothing calls it.
EXPORT NORETURN void stub_binder(void) __asm__("dyld_stub_binder");
void stub_binder(void) { __builtin_trap(); }

// clang calls this before a function moves the stack pointer far, to touch
// every page on the way. The guest's stack is mapped as a whole, so there is
// nothing to do. It must keep all registers.
EXPORT __attribute__((naked)) void __chkstk_darwin(void) { __asm__("ret"); }
