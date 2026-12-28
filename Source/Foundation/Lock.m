// Locks, on the mutexes and conditions of libSystem.
#include "Foundation.h"

typedef struct {
    long opaque[8];
} pthread_mutex_t;
typedef struct {
    long opaque[6];
} pthread_cond_t;
typedef struct {
    long opaque[2];
} pthread_mutexattr_t;
struct timespec {
    long seconds, nanoseconds;
};
int pthread_mutex_init(pthread_mutex_t *mutex, const pthread_mutexattr_t *attributes);
int pthread_mutex_destroy(pthread_mutex_t *mutex);
int pthread_mutex_lock(pthread_mutex_t *mutex);
int pthread_mutex_trylock(pthread_mutex_t *mutex);
int pthread_mutex_unlock(pthread_mutex_t *mutex);
int pthread_mutexattr_init(pthread_mutexattr_t *attributes);
int pthread_mutexattr_settype(pthread_mutexattr_t *attributes, int type);
int pthread_cond_init(pthread_cond_t *condition, const void *attributes);
int pthread_cond_destroy(pthread_cond_t *condition);
int pthread_cond_wait(pthread_cond_t *condition, pthread_mutex_t *mutex);
int pthread_cond_timedwait_relative_np(pthread_cond_t *condition, pthread_mutex_t *mutex, const struct timespec *time);
int pthread_cond_signal(pthread_cond_t *condition);
int pthread_cond_broadcast(pthread_cond_t *condition);
enum { MUTEX_NORMAL = 0, MUTEX_RECURSIVE = 2 };

static void start_mutex(pthread_mutex_t *mutex, int type) {
    pthread_mutexattr_t attributes;
    pthread_mutexattr_init(&attributes);
    pthread_mutexattr_settype(&attributes, type);
    pthread_mutex_init(mutex, &attributes);
}

// Apple: "The NSLock class reports such errors by printing an error message to the
// console". The words are those that programs on macOS have shown.
static void report_unlock(id lock, SEL selector) {
    NSLog(@"*** -[%s %s]: lock (%@) unlocked when not locked", class_getName(object_getClass(lock)), sel_getName(selector), lock);
}
// Gives a mutex back that only its owner can lock again. NO if nobody had it.
static BOOL release_mutex(pthread_mutex_t *mutex) {
    BOOL was_locked = pthread_mutex_trylock(mutex) != 0;
    pthread_mutex_unlock(mutex);
    return was_locked;
}

// Waits with the mutex in hand. NO if the time was over.
static BOOL wait_until(pthread_cond_t *condition, pthread_mutex_t *mutex, NSDate *limit) {
    double seconds = limit.timeIntervalSinceNow;
    if (!(seconds > 0)) seconds = 0;
    if (seconds > 1e9) return !pthread_cond_wait(condition, mutex);
    struct timespec time = {(long)seconds, (long)((seconds - (long)seconds) * 1e9)};
    return !pthread_cond_timedwait_relative_np(condition, mutex, &time);
}

// A mutex of macOS cannot be waited for until a time. Those who do that sleep on a
// condition of their own, and whoever gives the lock back looks if there are any.
struct lock {
    pthread_mutex_t mutex, guard;
    pthread_cond_t is_free;
    int waiting;
};
static void start_lock(struct lock *lock, int type) {
    start_mutex(&lock->mutex, type);
    start_mutex(&lock->guard, MUTEX_NORMAL);
    pthread_cond_init(&lock->is_free, NULL);
}
static void end_lock(struct lock *lock) {
    pthread_mutex_destroy(&lock->mutex);
    pthread_mutex_destroy(&lock->guard);
    pthread_cond_destroy(&lock->is_free);
}
static BOOL lock_until(struct lock *lock, NSDate *limit) {
    if (!pthread_mutex_trylock(&lock->mutex)) return YES;
    pthread_mutex_lock(&lock->guard);
    // Before the next try, so that the owner sees either this or a free lock.
    __atomic_add_fetch(&lock->waiting, 1, __ATOMIC_SEQ_CST);
    __atomic_thread_fence(__ATOMIC_SEQ_CST);
    BOOL has_time = YES, is_locked;
    while (!(is_locked = !pthread_mutex_trylock(&lock->mutex)) && has_time) has_time = wait_until(&lock->is_free, &lock->guard, limit);
    __atomic_sub_fetch(&lock->waiting, 1, __ATOMIC_SEQ_CST);
    pthread_mutex_unlock(&lock->guard);
    return is_locked;
}
static void wake_waiting(struct lock *lock) {
    __atomic_thread_fence(__ATOMIC_SEQ_CST);
    if (!__atomic_load_n(&lock->waiting, __ATOMIC_SEQ_CST)) return;
    pthread_mutex_lock(&lock->guard);
    pthread_cond_broadcast(&lock->is_free);
    pthread_mutex_unlock(&lock->guard);
}

static NSString *describe(id lock, NSString *name) {
    return [NSString stringWithFormat:@"<%s: %p> '%@'", class_getName(object_getClass(lock)), (__bridge void *)lock, name];
}

#define LOCK(class, type, release)                                                                                     \
    @implementation class {                                                                                            \
        struct lock lock;                                                                                              \
    }                                                                                                                  \
    -(instancetype)init {                                                                                              \
        if ((self = [super init])) start_lock(&lock, type);                                                            \
        return self;                                                                                                   \
    }                                                                                                                  \
    -(void)dealloc {                                                                                                   \
        end_lock(&lock);                                                                                               \
    }                                                                                                                  \
    -(void)lock {                                                                                                      \
        pthread_mutex_lock(&lock.mutex);                                                                               \
    }                                                                                                                  \
    -(BOOL)tryLock {                                                                                                   \
        return !pthread_mutex_trylock(&lock.mutex);                                                                    \
    }                                                                                                                  \
    -(BOOL)lockBeforeDate : (NSDate *)limit {                                                                          \
        return lock_until(&lock, limit);                                                                               \
    }                                                                                                                  \
    -(void)unlock {                                                                                                    \
        if (!release(&lock.mutex)) report_unlock(self, _cmd);                                                          \
        wake_waiting(&lock);                                                                                           \
    }                                                                                                                  \
    -(NSString *)description {                                                                                         \
        return describe(self, _name);                                                                                  \
    }                                                                                                                  \
    @end
// A recursive mutex knows its owner and refuses others.
#define release_recursive(mutex) (!pthread_mutex_unlock(mutex))
LOCK(NSLock, MUTEX_NORMAL, release_mutex)
LOCK(NSRecursiveLock, MUTEX_RECURSIVE, release_recursive)

@implementation NSCondition {
    pthread_mutex_t mutex;
    pthread_cond_t condition;
}
- (instancetype)init {
    if (!(self = [super init])) return nil;
    start_mutex(&mutex, MUTEX_NORMAL);
    pthread_cond_init(&condition, NULL);
    return self;
}
- (void)dealloc {
    pthread_mutex_destroy(&mutex);
    pthread_cond_destroy(&condition);
}
- (void)lock {
    pthread_mutex_lock(&mutex);
}
- (BOOL)tryLock {
    return !pthread_mutex_trylock(&mutex);
}
- (void)unlock {
    if (!release_mutex(&mutex)) report_unlock(self, _cmd);
}
- (void)wait {
    pthread_cond_wait(&condition, &mutex);
}
- (BOOL)waitUntilDate:(NSDate *)limit {
    return wait_until(&condition, &mutex, limit);
}
- (void)signal {
    pthread_cond_signal(&condition);
}
- (void)broadcast {
    pthread_cond_broadcast(&condition);
}
- (NSString *)description {
    return describe(self, _name);
}
@end

@implementation NSConditionLock {
    pthread_mutex_t mutex; // only for the two below, so it is never held for long
    pthread_cond_t changed;
    BOOL is_locked;
    NSInteger value;
}
- (instancetype)init {
    return [self initWithCondition:0];
}
- (instancetype)initWithCondition:(NSInteger)condition {
    if (!(self = [super init])) return nil;
    start_mutex(&mutex, MUTEX_NORMAL);
    pthread_cond_init(&changed, NULL);
    value = condition;
    return self;
}
- (void)dealloc {
    pthread_mutex_destroy(&mutex);
    pthread_cond_destroy(&changed);
}
// Without a limit it waits as long as it takes.
- (BOOL)lockIf:(const NSInteger *)wanted before:(NSDate *)limit {
    pthread_mutex_lock(&mutex);
    BOOL has_time = YES;
#define IS_READY (!is_locked && (!wanted || *wanted == value))
    while (!IS_READY && has_time) {
        if (limit) {
            has_time = wait_until(&changed, &mutex, limit);
        } else {
            pthread_cond_wait(&changed, &mutex);
        }
    }
    BOOL is_ready = IS_READY;
    if (is_ready) is_locked = YES;
    pthread_mutex_unlock(&mutex);
    return is_ready;
}
- (void)unlockAndSet:(const NSInteger *)condition for:(SEL)selector {
    pthread_mutex_lock(&mutex);
    BOOL was_locked = is_locked;
    is_locked = NO;
    if (condition) value = *condition;
    pthread_cond_broadcast(&changed);
    pthread_mutex_unlock(&mutex);
    if (!was_locked) report_unlock(self, selector);
}
- (NSInteger)condition {
    pthread_mutex_lock(&mutex);
    NSInteger condition = value;
    pthread_mutex_unlock(&mutex);
    return condition;
}
- (void)lock {
    [self lockIf:NULL before:nil];
}
- (void)unlock {
    [self unlockAndSet:NULL for:_cmd];
}
- (BOOL)tryLock {
    return [self lockIf:NULL before:NSDate.distantPast];
}
- (BOOL)lockBeforeDate:(NSDate *)limit {
    return [self lockIf:NULL before:limit];
}
- (void)lockWhenCondition:(NSInteger)condition {
    [self lockIf:&condition before:nil];
}
- (BOOL)tryLockWhenCondition:(NSInteger)condition {
    return [self lockIf:&condition before:NSDate.distantPast];
}
- (BOOL)lockWhenCondition:(NSInteger)condition beforeDate:(NSDate *)limit {
    return [self lockIf:&condition before:limit];
}
- (void)unlockWithCondition:(NSInteger)condition {
    [self unlockAndSet:&condition for:_cmd];
}
- (NSString *)description {
    return describe(self, _name);
}
@end
