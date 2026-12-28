// Run loops, timers and threads.
//
// A run loop has lists of timers, blocks and observers, each for some modes. It
// sleeps in poll() until the next timer, or until another thread writes to its
// pipe because the lists changed.
#include "Foundation.h"

struct poll_entry {
    int descriptor;
    short events, results;
};
int poll(struct poll_entry *entries, unsigned count, int milliseconds);
int pipe(int descriptors[2]);
int fcntl(int descriptor, int command, ...);
int close(int descriptor);
long read(int descriptor, void *bytes, size_t size);
long write(int descriptor, const void *bytes, size_t size);
struct seconds {
    long seconds, nanoseconds;
};
int nanosleep(const struct seconds *time, struct seconds *rest);
int pthread_main_np(void);
int pthread_key_create(unsigned long *key, void (*destructor)(void *));
int pthread_setspecific(unsigned long key, const void *value);
void *pthread_getspecific(unsigned long key);
int pthread_create(void **thread, const void *attributes, void *(*start)(void *), void *argument);
int pthread_detach(void *thread);
int pthread_setname_np(const char *name);

// The main queue of Grand Central Dispatch, in libSystem's Queue.c.
void idunn_on_main_queue(void (*wake)(void));
BOOL idunn_run_main_queue(void);

enum { SET_DESCRIPTOR_FLAGS = 2, CLOSE_ON_EXEC = 1, SET_FLAGS = 4, NONBLOCK = 4, CAN_READ = 1 };

NSString *const NSDefaultRunLoopMode = @"kCFRunLoopDefaultMode";
NSString *const NSRunLoopCommonModes = @"kCFRunLoopCommonModes";
NSString *const NSThreadWillExitNotification = @"NSThreadWillExitNotification";

static NSMutableSet *common_modes(void) {
    static NSMutableSet *modes;
    @synchronized([NSRunLoop class]) {
        if (!modes) modes = [NSMutableSet setWithObject:NSDefaultRunLoopMode];
        return modes;
    }
}
void idunn_add_common_mode(NSString *mode) {
    NSMutableSet *modes = common_modes();
    @synchronized(modes) {
        [modes addObject:mode];
    }
}
static BOOL is_for_mode(NSArray *modes, NSString *mode) {
    if ([modes containsObject:mode]) return YES;
    if (![modes containsObject:NSRunLoopCommonModes]) return NO;
    NSMutableSet *common = common_modes();
    @synchronized(common) {
        return [common containsObject:mode];
    }
}

// ---- Timers ----

@interface NSTimer () {
    @package
    id target;
    SEL selector;
    void (^block)(NSTimer *timer);
    // Seconds since the reference date.
    NSTimeInterval next;
    BOOL is_valid, repeats;
    NSMutableArray *modes;
    __weak NSRunLoop *loop;
}
@end

// A CFRunLoopObserver, which hears what a loop is about to do.
@interface IdunnRunLoopObserver : NSObject {
    @package
    unsigned long activities;
    long order;
    BOOL is_valid, is_firing, repeats;
    void (^block)(IdunnRunLoopObserver *observer, unsigned long activity);
    NSMutableArray *modes;
    __weak NSRunLoop *loop;
}
@end
@implementation IdunnRunLoopObserver
@end
enum { ENTRY = 1, BEFORE_TIMERS = 2, BEFORE_SOURCES = 4, BEFORE_WAITING = 32, AFTER_WAITING = 64, EXIT = 128 }; // CFRunLoop.h

@interface NSRunLoop () {
    @package
    NSMutableArray *timers, *blocks;
    NSMutableArray *observers; // by their order
    NSMutableArray *holds; // modes that something outside of the loop adds blocks to
    int wake[2];
    NSString *mode;
    BOOL is_stopped;
}
- (void)wakeUp;
@end
void CFRunLoopObserverInvalidate(IdunnRunLoopObserver *observer);

@implementation NSTimer
- (instancetype)initWithFireDate:(NSDate *)date
                        interval:(NSTimeInterval)seconds
                          target:(id)to
                        selector:(SEL)what
                        userInfo:(id)info
                         repeats:(BOOL)again {
    if ((self = [super init])) {
        target = to;
        selector = what;
        _userInfo = info;
        repeats = again;
        // Apple's shortest interval.
        if (seconds <= 0) seconds = 0.0001;
        _timeInterval = again ? seconds : 0;
        next = date.timeIntervalSinceReferenceDate;
        is_valid = YES;
        modes = [NSMutableArray array];
    }
    return self;
}
+ (NSTimer *)timerWithTimeInterval:(NSTimeInterval)seconds target:(id)target selector:(SEL)selector userInfo:(id)info repeats:(BOOL)repeats {
    NSDate *date = [NSDate dateWithTimeIntervalSinceNow:seconds > 0 ? seconds : 0.0001];
    return [[self alloc] initWithFireDate:date interval:seconds target:target selector:selector userInfo:info repeats:repeats];
}
+ (NSTimer *)timerWithTimeInterval:(NSTimeInterval)seconds repeats:(BOOL)repeats block:(void (^)(NSTimer *timer))block {
    NSTimer *timer = [self timerWithTimeInterval:seconds target:nil selector:NULL userInfo:nil repeats:repeats];
    timer->block = [block copy];
    return timer;
}
+ (NSTimer *)scheduledTimerWithTimeInterval:(NSTimeInterval)seconds
                                     target:(id)target
                                   selector:(SEL)selector
                                   userInfo:(id)info
                                    repeats:(BOOL)repeats {
    NSTimer *timer = [self timerWithTimeInterval:seconds target:target selector:selector userInfo:info repeats:repeats];
    [[NSRunLoop currentRunLoop] addTimer:timer forMode:NSDefaultRunLoopMode];
    return timer;
}
+ (NSTimer *)scheduledTimerWithTimeInterval:(NSTimeInterval)seconds repeats:(BOOL)repeats block:(void (^)(NSTimer *timer))block {
    NSTimer *timer = [self timerWithTimeInterval:seconds repeats:repeats block:block];
    [[NSRunLoop currentRunLoop] addTimer:timer forMode:NSDefaultRunLoopMode];
    return timer;
}
- (void)fire {
    if (!is_valid) return;
    if (block) {
        block(self);
    } else {
        ((void (*)(id, SEL, id))objc_msgSend)(target, selector, self);
    }
    if (!repeats) [self invalidate];
}
- (void)invalidate {
    is_valid = NO;
    target = nil;
    block = nil;
    _userInfo = nil;
    NSRunLoop *owner = loop;
    if (!owner) return;
    @synchronized(owner) {
        [owner->timers removeObjectIdenticalTo:self];
    }
}
- (BOOL)isValid {
    return is_valid;
}
- (NSDate *)fireDate {
    return [NSDate dateWithTimeIntervalSinceReferenceDate:next];
}
- (void)setFireDate:(NSDate *)date {
    next = date.timeIntervalSinceReferenceDate;
    [loop wakeUp];
}
@end

// ---- Run loops ----

@interface IdunnRunLoopBlock : NSObject {
    @package
    NSArray *modes;
    void (^block)(void);
}
@end
@implementation IdunnRunLoopBlock
@end

static NSTimeInterval now(void) { return [NSDate date].timeIntervalSinceReferenceDate; }

static void release_value(void *value) { (void)(__bridge_transfer id)value; }

// The value of a thread, which `make` creates at the first use.
static id thread_value(unsigned long *key, BOOL *has_key, id (^make)(void)) {
    @synchronized([NSThread class]) {
        if (!*has_key) *has_key = !pthread_key_create(key, release_value);
    }
    void *value = pthread_getspecific(*key);
    if (!value) {
        value = (__bridge_retained void *)make();
        pthread_setspecific(*key, value);
    }
    return (__bridge id)value;
}

static NSRunLoop *main_loop;
// Where the main loop's input comes from, for all common modes.
static int input_descriptor = -1;
static BOOL (*take_input)(void);
void idunn_set_main_input(int descriptor, BOOL (*take)(void)) {
    input_descriptor = descriptor;
    take_input = take;
}
static void wake_main_loop(void) { [main_loop wakeUp]; }

@implementation NSRunLoop
+ (NSRunLoop *)mainRunLoop {
    @synchronized(self) {
        if (!main_loop) {
            main_loop = [NSRunLoop new];
            idunn_on_main_queue(wake_main_loop);
        }
        return main_loop;
    }
}
+ (NSRunLoop *)currentRunLoop {
    static unsigned long key;
    static BOOL has_key;
    if (pthread_main_np()) return [self mainRunLoop];
    return thread_value(&key, &has_key, ^{ return [NSRunLoop new]; });
}
- (instancetype)init {
    if ((self = [super init])) {
        timers = [NSMutableArray array];
        blocks = [NSMutableArray array];
        observers = [NSMutableArray array];
        holds = [NSMutableArray array];
        if (pipe(wake)) [NSException raise:NSGenericException format:@"no descriptors are left for a run loop"];
        for (int i = 0; i < 2; i++) {
            fcntl(wake[i], SET_DESCRIPTOR_FLAGS, CLOSE_ON_EXEC);
            fcntl(wake[i], SET_FLAGS, NONBLOCK);
        }
    }
    return self;
}
- (void)dealloc {
    close(wake[0]);
    close(wake[1]);
}
- (void)wakeUp {
    // A full pipe wakes it as well.
    (void)write(wake[1], "", 1);
}
- (NSString *)currentMode {
    return mode;
}
- (void)addTimer:(NSTimer *)timer forMode:(NSString *)name {
    if (!timer.valid) return;
    @synchronized(self) {
        timer->loop = self;
        [timer->modes addObject:name];
        if ([timers indexOfObjectIdenticalTo:timer] == NSNotFound) [timers addObject:timer];
    }
    [self wakeUp];
}
- (void)performInModes:(NSArray *)modes block:(void (^)(void))block {
    IdunnRunLoopBlock *entry = [IdunnRunLoopBlock new];
    entry->modes = [modes copy];
    entry->block = [block copy];
    @synchronized(self) {
        [blocks addObject:entry];
    }
    [self wakeUp];
}
- (void)performBlock:(void (^)(void))block {
    [self performInModes:@[NSDefaultRunLoopMode] block:block];
}

// The timer of a mode that is due first.
- (NSTimer *)firstTimer:(NSString *)name {
    NSTimer *first = nil;
    @synchronized(self) {
        for (NSTimer *timer in timers) {
            if (is_for_mode(timer->modes, name) && (!first || timer->next < first->next)) first = timer;
        }
    }
    return first;
}
- (BOOL)runBlocks:(NSString *)name {
    NSMutableArray *due = [NSMutableArray array];
    @synchronized(self) {
        for (NSUInteger i = 0; i < blocks.count;) {
            IdunnRunLoopBlock *entry = blocks[i];
            if (is_for_mode(entry->modes, name)) {
                [due addObject:entry];
                [blocks removeObjectAtIndex:i];
            } else {
                i++;
            }
        }
    }
    for (IdunnRunLoopBlock *entry in due) entry->block();
    return due.count != 0;
}
- (BOOL)runTimers:(NSString *)name {
    NSTimeInterval start = now();
    BOOL ran = NO;
    // A timer that is due again at once waits for the next round.
    for (NSTimer *timer; (timer = [self firstTimer:name]) && timer->next <= start;) {
        ran = YES;
        if (timer->repeats) {
            // Times that were missed are left out, and the rhythm stays.
            NSTimeInterval late = start - timer->next;
            timer->next += timer.timeInterval * (1 + (double)(unsigned long)(late / timer.timeInterval));
            if (timer->next <= start) timer->next = start + timer.timeInterval;
        } else {
            @synchronized(self) {
                [timers removeObjectIdenticalTo:timer];
            }
        }
        [timer fire];
    }
    return ran;
}
// What is in the main queue belongs to all common modes.
- (BOOL)runMainQueue:(NSString *)name {
    return self == main_loop && is_for_mode(@[NSRunLoopCommonModes], name) && idunn_run_main_queue();
}
- (BOOL)hasInput:(NSString *)name {
    return self == main_loop && take_input && is_for_mode(@[NSRunLoopCommonModes], name);
}
- (BOOL)runInput:(NSString *)name {
    BOOL ran = NO;
    if (![self hasInput:name]) return NO;
    while (take_input()) ran = YES;
    return ran;
}
- (void)tell:(unsigned long)activity mode:(NSString *)name {
    NSMutableArray *told = nil;
    @synchronized(self) {
        for (IdunnRunLoopObserver *observer in observers) {
            if (!(observer->activities & activity) || observer->is_firing || !is_for_mode(observer->modes, name)) continue;
            if (!told) told = [NSMutableArray array];
            [told addObject:observer];
        }
    }
    for (IdunnRunLoopObserver *observer in told) {
        if (!observer->is_valid) continue; // since another one was told
        observer->is_firing = YES;
        observer->block(observer, activity);
        observer->is_firing = NO;
        if (!observer->repeats) CFRunLoopObserverInvalidate(observer);
    }
}
// Returns whether there was input.
- (BOOL)step:(NSString *)name limit:(NSDate *)limit descriptor:(int)descriptor {
    @autoreleasepool {
        NSString *before = mode;
        mode = name;
        @try {
            [self tell:BEFORE_TIMERS mode:name];
            [self tell:BEFORE_SOURCES mode:name];
            BOOL had_input = [self runInput:name], ran = [self runBlocks:name] | had_input;
            ran |= [self runMainQueue:name];
            if ([self runTimers:name] || ran) return had_input;
            BOOL waits = limit.timeIntervalSinceNow > 0;
            if (waits) [self tell:BEFORE_WAITING mode:name];
            if (descriptor < 0 && [self hasInput:name]) descriptor = input_descriptor;
            NSTimer *timer = [self firstTimer:name];
            NSTimeInterval end = limit ? limit.timeIntervalSinceReferenceDate : 0, start = now();
            if (timer && timer->next < end) end = timer->next;
            // Rounded up, so that a timer is due afterwards. Long waits have parts, and
            // for a very short one poll() would take much too long.
            NSTimeInterval wait = end - start < 0.0002 ? 0 : (end - start) * 1000 + 1;
            struct poll_entry entries[] = {{wake[0], CAN_READ, 0}, {descriptor, CAN_READ, 0}};
            poll(entries, descriptor < 0 ? 1 : 2, wait > 1000000 ? 1000000 : (int)wait);
            char bytes[64];
            while (entries[0].results && read(wake[0], bytes, sizeof bytes) == sizeof bytes) {
            }
            if (waits) [self tell:AFTER_WAITING mode:name];
            had_input = [self runInput:name];
            [self runBlocks:name];
            [self runMainQueue:name];
            [self runTimers:name];
            return had_input;
        } @finally {
            mode = before;
        }
    }
}
- (NSDate *)limitDateForMode:(NSString *)name {
    [self runTimers:name];
    NSTimer *timer = [self firstTimer:name];
    return timer ? timer.fireDate : [NSDate distantFuture];
}
- (BOOL)hasWork:(NSString *)name {
    if ([self firstTimer:name]) return YES;
    @synchronized(self) {
        for (IdunnRunLoopBlock *entry in blocks) {
            if (is_for_mode(entry->modes, name)) return YES;
        }
        return is_for_mode(holds, name);
    }
}
- (BOOL)runMode:(NSString *)name beforeDate:(NSDate *)limit {
    // The main thread can always get work from others.
    if (self != [NSRunLoop mainRunLoop] && ![self hasWork:name]) return NO;
    [self tell:ENTRY mode:name];
    [self step:name limit:limit descriptor:-1];
    [self tell:EXIT mode:name];
    return YES;
}
- (void)runUntilDate:(NSDate *)limit {
    while (limit.timeIntervalSinceNow > 0 && [self runMode:NSDefaultRunLoopMode beforeDate:limit]) {
    }
}
- (void)run {
    [self runUntilDate:[NSDate distantFuture]];
}
@end

void idunn_hold_run_loop(NSRunLoop *loop, NSString *mode, BOOL holds) {
    @synchronized(loop) {
        NSUInteger index = [loop->holds indexOfObject:mode];
        if (holds) {
            [loop->holds addObject:mode];
        } else if (index != NSNotFound) {
            [loop->holds removeObjectAtIndex:index];
        }
    }
}

// ---- CoreFoundation's functions ----

// A CFRunLoop is an NSRunLoop here, and the names of modes are strings.
EXPORT const void *const kCFRunLoopDefaultMode = (__bridge const void *)@"kCFRunLoopDefaultMode";
EXPORT const void *const kCFRunLoopCommonModes = (__bridge const void *)@"kCFRunLoopCommonModes";
enum { RUN_FINISHED = 1, RUN_STOPPED, RUN_TIMED_OUT, RUN_HANDLED_SOURCE };

EXPORT NSRunLoop *CFRunLoopGetCurrent(void) { return [NSRunLoop currentRunLoop]; }
EXPORT NSRunLoop *CFRunLoopGetMain(void) { return [NSRunLoop mainRunLoop]; }
static int run_in_mode(NSRunLoop *loop, NSString *mode, double seconds, BOOL returns_after_source) {
    NSTimeInterval end = now() + seconds;
    NSDate *limit = [NSDate dateWithTimeIntervalSinceReferenceDate:end];
    loop->is_stopped = NO;
    do {
        // The main loop always has the main queue.
        if (loop != main_loop && ![loop hasWork:mode]) return RUN_FINISHED;
        BOOL had_input = [loop step:mode limit:limit descriptor:-1];
        if (loop->is_stopped) {
            loop->is_stopped = NO; // only the innermost run ends
            return RUN_STOPPED;
        }
        if (had_input && returns_after_source) return RUN_HANDLED_SOURCE;
    } while (now() < end);
    return RUN_TIMED_OUT;
}
EXPORT int CFRunLoopRunInMode(NSString *mode, double seconds, BOOL returns_after_source) {
    NSRunLoop *loop = [NSRunLoop currentRunLoop];
    if (loop != main_loop && ![loop hasWork:mode]) return RUN_FINISHED;
    [loop tell:ENTRY mode:mode];
    int result = run_in_mode(loop, mode, seconds, returns_after_source);
    [loop tell:EXIT mode:mode];
    return result;
}
EXPORT void CFRunLoopRun(void) {
    int result;
    do {
        result = CFRunLoopRunInMode(NSDefaultRunLoopMode, 1e10, NO);
    } while (result != RUN_STOPPED && result != RUN_FINISHED);
}
EXPORT void CFRunLoopStop(NSRunLoop *loop) {
    loop->is_stopped = YES;
    [loop wakeUp];
}
EXPORT void CFRunLoopWakeUp(NSRunLoop *loop) { [loop wakeUp]; }
EXPORT void CFRunLoopPerformBlock(NSRunLoop *loop, id mode, void (^block)(void)) {
    [loop performInModes:[mode isKindOfClass:[NSArray class]] ? mode : @[mode] block:block];
}

EXPORT BOOL CFRunLoopContainsTimer(NSRunLoop *loop, NSTimer *timer, NSString *mode) {
    return timer->loop == loop && timer.valid && is_for_mode(timer->modes, mode);
}
// The modes that have something, and those that are always there.
EXPORT const void *CFRunLoopCopyAllModes(NSRunLoop *loop) {
    NSMutableSet *modes, *common = common_modes();
    @synchronized(common) {
        modes = [common mutableCopy];
    }
    @synchronized(loop) {
        for (NSTimer *timer in loop->timers) [modes addObjectsFromArray:timer->modes];
        for (IdunnRunLoopObserver *observer in loop->observers) [modes addObjectsFromArray:observer->modes];
        for (IdunnRunLoopBlock *entry in loop->blocks) [modes addObjectsFromArray:entry->modes];
        [modes addObjectsFromArray:loop->holds];
    }
    [modes removeObject:NSRunLoopCommonModes];
    return (__bridge_retained const void *)modes.allObjects;
}

EXPORT const void *CFRunLoopObserverCreateWithHandler(const void *allocator, unsigned long activities, BOOL repeats, long order,
                                                      void (^block)(IdunnRunLoopObserver *observer, unsigned long activity)) {
    if (!block) return NULL;
    IdunnRunLoopObserver *observer = [IdunnRunLoopObserver new];
    observer->activities = activities;
    observer->repeats = repeats;
    observer->order = order;
    observer->block = [block copy];
    observer->modes = [NSMutableArray array];
    observer->is_valid = YES;
    return (__bridge_retained const void *)observer;
}
// An observer belongs to the first loop that gets it.
EXPORT void CFRunLoopAddObserver(NSRunLoop *loop, IdunnRunLoopObserver *observer, NSString *mode) {
    @synchronized(loop) {
        if (!observer->is_valid || (observer->loop && observer->loop != loop)) return;
        observer->loop = loop;
        [observer->modes addObject:mode];
        if ([loop->observers indexOfObjectIdenticalTo:observer] != NSNotFound) return;
        NSUInteger at = loop->observers.count;
        while (at && ((IdunnRunLoopObserver *)loop->observers[at - 1])->order > observer->order) at--;
        [loop->observers insertObject:observer atIndex:at];
    }
}
EXPORT void CFRunLoopObserverInvalidate(IdunnRunLoopObserver *observer) {
    NSRunLoop *loop = observer->loop;
    observer->is_valid = NO;
    if (!loop) return;
    @synchronized(loop) {
        [loop->observers removeObjectIdenticalTo:observer];
    }
}

void idunn_run_loop_step(NSRunLoop *loop, NSString *mode, NSDate *limit, int descriptor) {
    [loop step:mode limit:limit descriptor:descriptor];
}

// ---- Later calls ----

// The timer of a delayed call, which can be found again to cancel it.
@interface IdunnDelayedCall : NSTimer {
    @package
    id receiver, argument;
    SEL method;
}
@end
@implementation IdunnDelayedCall
@end

@implementation NSObject (NSDelayedPerforming)
- (void)performSelector:(SEL)selector withObject:(id)object afterDelay:(NSTimeInterval)delay {
    [self performSelector:selector withObject:object afterDelay:delay inModes:@[NSDefaultRunLoopMode]];
}
- (void)performSelector:(SEL)selector withObject:(id)object afterDelay:(NSTimeInterval)delay inModes:(NSArray *)modes {
    IdunnDelayedCall *call = (IdunnDelayedCall *)[IdunnDelayedCall
        timerWithTimeInterval:delay
                      repeats:NO
                        block:^(NSTimer *timer) { ((void (*)(id, SEL, id))objc_msgSend)(self, selector, object); }];
    call->receiver = self;
    call->argument = object;
    call->method = selector;
    for (NSString *mode in modes) [[NSRunLoop currentRunLoop] addTimer:call forMode:mode];
}
static void cancel_calls(id target, BOOL all, SEL selector, id object) {
    NSRunLoop *loop = [NSRunLoop currentRunLoop];
    NSArray *timers;
    @synchronized(loop) {
        timers = [loop->timers copy];
    }
    for (NSTimer *timer in timers) {
        if (![timer isKindOfClass:[IdunnDelayedCall class]]) continue;
        IdunnDelayedCall *call = (IdunnDelayedCall *)timer;
        if (call->receiver != target) continue;
        if (all || (call->method == selector && (call->argument == object || [call->argument isEqual:object]))) [call invalidate];
    }
}
+ (void)cancelPreviousPerformRequestsWithTarget:(id)target {
    cancel_calls(target, YES, NULL, nil);
}
+ (void)cancelPreviousPerformRequestsWithTarget:(id)target selector:(SEL)selector object:(id)object {
    cancel_calls(target, NO, selector, object);
}
- (void)performSelectorOnMainThread:(SEL)selector withObject:(id)object waitUntilDone:(BOOL)waits {
    [self performSelectorOnMainThread:selector withObject:object waitUntilDone:waits modes:@[NSRunLoopCommonModes]];
}
- (void)performSelectorOnMainThread:(SEL)selector withObject:(id)object waitUntilDone:(BOOL)waits modes:(NSArray *)modes {
    void (^call)(void) = ^{ ((void (*)(id, SEL, id))objc_msgSend)(self, selector, object); };
    if (waits && pthread_main_np()) return call();
    int done[2] = {-1, -1};
    if (waits && pipe(done)) [NSException raise:NSGenericException format:@"no descriptors are left to wait for the main thread"];
    int end = done[1];
    [[NSRunLoop mainRunLoop] performInModes:modes
                                      block:^{
                                          call();
                                          if (end >= 0) close(end);
                                      }];
    if (!waits) return;
    // The other end closes when the call is over.
    struct poll_entry entry = {done[0], CAN_READ, 0};
    while (poll(&entry, 1, -1) < 1) {
    }
    close(done[0]);
}
- (void)performSelectorInBackground:(SEL)selector withObject:(id)object {
    [NSThread detachNewThreadSelector:selector toTarget:self withObject:object];
}
@end

// ---- Threads ----

@implementation NSThread {
    id target, argument;
    SEL selector;
    void (^block)(void);
    BOOL is_main;
}
static BOOL has_threads;
static unsigned long thread_key;
static BOOL has_thread_key;

+ (NSThread *)mainThread {
    static NSThread *main;
    @synchronized(self) {
        if (!main) {
            main = [NSThread new];
            main->is_main = main->_executing = YES;
        }
        return main;
    }
}
+ (NSThread *)currentThread {
    if (pthread_main_np()) return [self mainThread];
    // For a thread that the program did not create with this class.
    return thread_value(&thread_key, &has_thread_key, ^{
        NSThread *thread = [NSThread new];
        thread->_executing = YES;
        return thread;
    });
}
+ (BOOL)isMainThread {
    return pthread_main_np() != 0;
}
+ (BOOL)isMultiThreaded {
    return has_threads;
}
+ (void)sleepForTimeInterval:(NSTimeInterval)seconds {
    if (seconds <= 0) return;
    struct seconds time = {(long)seconds, (long)((seconds - (double)(long)seconds) * 1e9)};
    while (nanosleep(&time, &time)) {
    }
}
+ (void)sleepUntilDate:(NSDate *)date {
    [self sleepForTimeInterval:date.timeIntervalSinceNow];
}
+ (void)detachNewThreadSelector:(SEL)selector toTarget:(id)target withObject:(id)object {
    [[[self alloc] initWithTarget:target selector:selector object:object] start];
}
+ (void)detachNewThreadWithBlock:(void (^)(void))block {
    [[[self alloc] initWithBlock:block] start];
}
- (instancetype)init {
    if ((self = [super init])) _threadDictionary = [NSMutableDictionary dictionary];
    return self;
}
- (instancetype)initWithTarget:(id)to selector:(SEL)what object:(id)object {
    if ((self = [self init])) {
        target = to;
        selector = what;
        argument = object;
    }
    return self;
}
- (instancetype)initWithBlock:(void (^)(void))body {
    if ((self = [self init])) block = [body copy];
    return self;
}
- (BOOL)isMainThread {
    return is_main;
}
- (void)cancel {
    _cancelled = YES;
}
- (void)main {
    if (block) {
        block();
    } else if (target) {
        ((void (*)(id, SEL, id))objc_msgSend)(target, selector, argument);
    }
}
static void *run_thread(void *argument) {
    @autoreleasepool {
        NSThread *thread = (__bridge NSThread *)argument;
        // The key keeps the thread now, and lets it go at the end.
        thread_value(&thread_key, &has_thread_key, ^{ return (__bridge_transfer id)argument; });
        if (thread.name) pthread_setname_np(thread.name.UTF8String);
        [thread main];
        [[NSNotificationCenter defaultCenter] postNotificationName:NSThreadWillExitNotification object:thread];
        thread->_executing = NO;
        thread->_finished = YES;
        thread->target = thread->argument = nil;
        thread->block = nil;
    }
    return NULL;
}
- (void)start {
    has_threads = _executing = YES;
    void *thread, *kept = (__bridge_retained void *)self;
    if (pthread_create(&thread, NULL, run_thread, kept)) {
        (void)(__bridge_transfer id)kept;
        _executing = NO;
        [NSException raise:NSGenericException format:@"the thread could not be started"];
    }
    pthread_detach(thread);
}
@end
