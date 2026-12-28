// @throw, @try, @catch and @finally with ARC, through frames of several kinds.
// Returns 42, or the number of the check that failed. With an argument nobody
// catches the exception.
typedef _Bool BOOL;
typedef unsigned long size_t;
typedef struct thread *pthread_t;
#define nil ((id)0)
#define NULL ((void *)0)
__attribute__((objc_root_class)) @interface NSObject {
    Class isa;
}
+ (void)initialize;
+ (instancetype)new;
- (instancetype)init;
- (void)dealloc;
- (Class)class;
@end
void qsort(void *data, size_t count, size_t size, int (*order)(const void *, const void *));
int pthread_create(pthread_t *thread, const void *attributes, void *(*start)(void *), void *argument);
int pthread_join(pthread_t thread, void **result);
int _Unwind_Backtrace(int (*function)(void *context, void *argument), void *argument);
unsigned long _Unwind_GetIP(void *context);

#define CHECK(number, condition)                                                                   \
    do {                                                                                           \
        if (!(condition)) return number;                                                           \
    } while (0)
#define NOINLINE __attribute__((noinline))

static int alive;
@interface Problem : NSObject {
    @public
    int code;
}
@end
@implementation Problem
- (instancetype)init {
    __atomic_add_fetch(&alive, 1, __ATOMIC_RELAXED);
    return self;
}
- (void)dealloc {
    __atomic_sub_fetch(&alive, 1, __ATOMIC_RELAXED);
}
@end
@interface Special : Problem
@end
@implementation Special
@end
@interface Other : Problem
@end
@implementation Other
@end

NOINLINE static void throw_problem(Problem *problem, int code) {
    problem->code = code;
    @throw problem;
}

// Registers that the frames between a @throw and its @catch have saved.
NOINLINE static double busy(int depth, double a, long b, Problem *problem) {
    double c = a * 1.5, d = a + b, e = a - b, f = c * d;
    long g = b * 3, h = b ^ 5, i = b + 7;
    char room[300];
    room[depth] = (char)b;
    __asm__ volatile("" : : "r"(room) : "memory");
    if (depth == 0) {
        throw_problem(problem, 5);
    } else {
        a += busy(depth - 1, a + 1, b + 1, problem);
    }
    return a + c + d + e + f + g + h + i + room[depth];
}

static int check_registers(void) {
    volatile double source = 2.5;
    volatile long number = 11;
    double a = source, b = source * 3, c = source + 9;
    long d = number, e = number * 7, f = number - 2;
    int code = 0;
    @try {
        busy(20, a, d, [Special new]);
    } @catch (Other *other) {
        code = 1;
    } @catch (Special *special) {
        code = special->code;
    }
    CHECK(1, code == 5);
    CHECK(2, a == 2.5 && b == 7.5 && c == 11.5 && d == 11 && e == 77 && f == 9);
    return 0;
}

static int check_order(void) {
    int trace = 0;
    @try {
        @try {
            @try {
                throw_problem([Problem new], 7);
            } @catch (Special *special) {
                trace = 9;
            } @finally {
                trace = trace * 10 + 1;
            }
        } @catch (Problem *problem) {
            trace = trace * 10 + 2;
            CHECK(10, problem->code == 7);
            @throw; // the same one again
        } @finally {
            trace = trace * 10 + 3;
        }
    } @catch (id anything) {
        trace = trace * 10 + 4;
        CHECK(11, [anything class] == [Problem class]);
        @try {
            throw_problem([Special new], 8); // while the other one is handled
        } @catch (...) {
            trace = trace * 10 + 5;
        }
        CHECK(12, ((Problem *)anything)->code == 7);
    }
    CHECK(13, trace == 12345);
    @try {
        trace = 6;
    } @finally {
        trace++;
    }
    CHECK(14, trace == 7);
    return 0;
}

// From a callback, through libSystem's qsort.
static int compare(const void *left, const void *right) {
    throw_problem([Other new], 3);
    return 0;
}
static int check_callback(void) {
    int numbers[] = {3, 1, 2}, code = 0;
    @try {
        qsort(numbers, 3, sizeof *numbers, compare);
    } @catch (Problem *problem) {
        code = problem->code;
    }
    CHECK(20, code == 3);
    void (^block)(void) = ^{
        throw_problem([Other new], 4);
    };
    @try {
        block();
    } @catch (Other *problem) {
        code = problem->code;
    }
    CHECK(21, code == 4);
    return 0;
}

static id gate;
static void *try_gate(void *argument) {
    @synchronized(gate) {
        return NULL;
    }
}
static int check_synchronized(void) {
    gate = [NSObject new];
    int caught = 0;
    @try {
        @synchronized(gate) {
            throw_problem([Problem new], 1);
        }
    } @catch (Problem *problem) {
        caught = 1;
    }
    CHECK(30, caught);
    pthread_t thread; // hangs if the lock is still held
    CHECK(31, pthread_create(&thread, NULL, try_gate, NULL) == 0);
    CHECK(32, pthread_join(thread, NULL) == 0);
    return 0;
}

@interface Fragile : NSObject
+ (int)value;
@end
@implementation Fragile
+ (void)initialize {
    throw_problem([Problem new], 2);
}
+ (int)value {
    return 6;
}
@end
static int check_initialize(void) {
    int caught = 0;
    @try {
        [Fragile value];
    } @catch (Problem *problem) {
        caught = problem->code;
    }
    CHECK(40, caught == 2 && [Fragile value] == 6);
    return 0;
}

static int count_frame(void *context, void *argument) {
    if (_Unwind_GetIP(context)) ++*(int *)argument;
    return 0;
}
NOINLINE static int depth(int more) {
    int frames = 0;
    if (more) {
        frames = depth(more - 1);
    } else {
        _Unwind_Backtrace(count_frame, &frames);
    }
    __asm__ volatile("" : "+r"(frames));
    return frames;
}

static void *work(void *argument) {
    for (int i = 0; i < 2000; i++) {
        int code = 0;
        @autoreleasepool {
            @try {
                busy(3, 1, i, [Special new]);
            } @catch (Special *special) {
                code = special->code;
            }
        }
        if (code != 5) return argument;
    }
    return NULL;
}

// An exception of another language goes through a @catch, and nobody else takes it.
struct foreign {
    unsigned long long language;
    void (*cleanup)(int reason, struct foreign *exception);
    unsigned long long private[2];
};
int _Unwind_RaiseException(struct foreign *exception);
static void throw_foreign(void) {
    static struct foreign exception = {0x1234, 0, {0, 0}};
    @try {
        _Unwind_RaiseException(&exception);
    } @catch (...) {
        @throw;
    }
}

int main(int count, char **arguments) {
    if (count > 2) throw_foreign();
    if (count > 1) throw_problem([Special new], 1);
    int (*const checks[])(void) = {check_registers, check_order, check_callback,
                                   check_synchronized, check_initialize};
    for (unsigned i = 0; i < sizeof checks / sizeof *checks; i++) {
        int result;
        @autoreleasepool {
            result = checks[i]();
        }
        if (result) return result;
    }
    CHECK(50, depth(5) == depth(0) + 5);
    // Four threads at once.
    alive = 0;
    pthread_t threads[4];
    for (int i = 0; i < 4; i++) {
        CHECK(51, pthread_create(&threads[i], NULL, work, &threads[i]) == 0);
    }
    for (int i = 0; i < 4; i++) {
        void *result;
        CHECK(52, pthread_join(threads[i], &result) == 0 && !result);
    }
    return 42;
}
