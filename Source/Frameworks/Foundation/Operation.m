// NSOperation, its subclasses and NSOperationQueue, on Grand Central Dispatch.
//
// One lock guards the state of all operations and queues, and no code of the program runs
// under it. An operation that says that it is ready goes into a list of its queue, which
// starts the first one of the highest priority as soon as it may run one more.
#include "Foundation.h"

int pthread_key_create(unsigned long *key, void (*destructor)(void *));
void *pthread_getspecific(unsigned long key);
int pthread_setspecific(unsigned long key, const void *value);
id dispatch_get_global_queue(long identifier, unsigned long flags);
id dispatch_queue_create(const char *label, id attribute) __attribute__((ns_returns_retained));
id dispatch_queue_attr_make_with_qos_class(id attribute, unsigned class, int priority);
void dispatch_async(id queue, void (^block)(void));
void dispatch_apply(size_t count, id queue, void (^block)(size_t index));
extern char _dispatch_main_q[], _dispatch_queue_attr_concurrent[];
IMP class_getMethodImplementation(Class class, SEL name);

NSString *const NSInvocationOperationVoidResultException = @"NSInvocationOperationVoidResultException";
NSString *const NSInvocationOperationCancelledException = @"NSInvocationOperationCancelledException";

enum { PRIORITIES = 5 };
enum place { WAITING, READY, STARTED };

@interface NSOperation () {
    @public
    NSOperationQueue *queue; // while it is in one, which lives as long
    NSMutableArray *dependencies, *unfinished;
    NSPointerArray *dependents; // weak, and may have some that do not wait any more
    void (^completion)(void);
    // What the methods of NSOperation itself say. A subclass can have its own answers.
    BOOL is_cancelled, is_executing, is_finished;
    BOOL has_begun, has_ended; // `start` was called, and isFinished was seen
    BOOL is_watched, is_barrier;
    enum place place;
    NSOperationQueuePriority priority;
    unsigned looks;
    unsigned long number, era; // in the queue
}
@end
@interface NSOperationQueue () {
    @public
    NSMutableArray *members, *ready[PRIORITIES];
    NSMutableArray *unsure; // members with an isReady of their own that said no
    NSInteger limit, running;
    BOOL is_main, is_suspended;
    // A barrier has an era of its own, and only members of the oldest era may start.
    unsigned long last_number, era;
    NSQualityOfService quality;
    NSString *name;
    id target, own_target; // dispatch queues: the program's, and ours if there is none
}
@end

static NSCondition *state;
static unsigned long current_key;
static void acquire(void) {
    static long once;
    idunn_once(&once, ^{
        state = [NSCondition new];
        pthread_key_create(&current_key, NULL);
    });
    [state lock];
}
static void release(void) { [state unlock]; }

static void refuse(NSString *reason) { [NSException raise:NSInvalidArgumentException format:@"%@", reason]; }

// ---- Starting what is ready ----

static unsigned rank(NSOperation *op) { return (unsigned)(NSOperationQueuePriorityVeryHigh - op->priority) / 4; }

// These two are called with the lock. The list keeps the order in which operations were added.
static void put_ready(NSOperation *op) {
    NSMutableArray *list = op->queue->ready[rank(op)];
    NSUInteger at = list.count;
    while (at && ((NSOperation *)list[at - 1])->number > op->number) at--;
    [list insertObject:op atIndex:at];
    op->place = READY;
}
static void take_ready(NSOperation *op) {
    [op->queue->ready[rank(op)] removeObjectIdenticalTo:op];
    op->place = WAITING;
}

static NSOperation *next_operation(NSOperationQueue *queue) { // with the lock
    if (queue->is_suspended || !queue->members.count) return nil;
    if (queue->limit != NSOperationQueueDefaultMaxConcurrentOperationCount && queue->running >= queue->limit) return nil;
    unsigned long era = ((NSOperation *)queue->members[0])->era;
    for (unsigned i = 0; i < PRIORITIES; i++) {
        NSOperation *op = queue->ready[i].firstObject;
        if (op && op->era == era) return op;
    }
    return nil;
}

static id target_of(NSOperationQueue *queue) { // with the lock
    if (queue->is_main) return (__bridge id)(void *)_dispatch_main_q;
    if (queue->target) return queue->target;
    if (!queue->own_target) {
        id attribute = (__bridge id)(void *)_dispatch_queue_attr_concurrent;
        if (queue->quality != NSQualityOfServiceDefault) attribute = dispatch_queue_attr_make_with_qos_class(attribute, (unsigned)queue->quality, 0);
        queue->own_target = dispatch_queue_create(queue->name.UTF8String, attribute);
    }
    return queue->own_target;
}

static void end_operation(NSOperation *op);

static void run(NSOperationQueue *queue, NSOperation *op) {
    void *before = pthread_getspecific(current_key);
    pthread_setspecific(current_key, (__bridge void *)queue);
    @autoreleasepool {
        [op start];
    }
    pthread_setspecific(current_key, before);
    // Its own `start` may have told nobody.
    if (op.isFinished) end_operation(op);
}

static void look(NSOperation *op);

static void start_operations(NSOperationQueue *queue) {
    acquire();
    NSArray *unsure = queue->unsure.count ? [queue->unsure copy] : nil;
    [queue->unsure removeAllObjects];
    release();
    for (NSOperation *op in unsure) look(op);
    acquire();
    for (NSOperation *op; (op = next_operation(queue));) {
        take_ready(op);
        op->place = STARTED;
        queue->running++;
        dispatch_async(target_of(queue), ^{ run(queue, op); });
    }
    release();
}

static BOOL overrides(NSOperation *op, SEL selector) {
    return class_getMethodImplementation(object_getClass(op), selector) != class_getMethodImplementation([NSOperation class], selector);
}

// Asks an operation whether it is ready. If several threads do, the last one to begin is right.
// swift-corelibs-foundation also asks again later if a class has an answer of its own.
static void look(NSOperation *op) {
    acquire();
    unsigned number = ++op->looks;
    BOOL waits = op->queue && op->place != STARTED;
    release();
    if (!waits) return;
    BOOL is_ready = op.isReady, is_unsure = !is_ready && overrides(op, @selector(isReady));
    acquire();
    NSOperationQueue *queue = op->queue;
    if (queue && number == op->looks && op->place != STARTED) {
        if (is_ready && op->place == WAITING) put_ready(op);
        if (!is_ready && op->place == READY) take_ready(op);
        if (is_unsure && [queue->unsure indexOfObjectIdenticalTo:op] == NSNotFound) [queue->unsure addObject:op];
    }
    release();
}
static void look_and_start(NSOperation *op) {
    look(op);
    acquire();
    NSOperationQueue *queue = op->queue;
    release();
    if (queue) start_operations(queue);
}

// ---- The end of an operation ----

// `op` does not hold up the other one any more.
static void let_go(NSOperation *dependent, NSOperation *op) {
    acquire();
    BOOL holds = [dependent->unfinished indexOfObjectIdenticalTo:op] != NSNotFound;
    BOOL is_last = holds && dependent->unfinished.count == 1 && !dependent->is_cancelled;
    if (holds && !is_last) [dependent->unfinished removeObjectIdenticalTo:op];
    release();
    if (!is_last) return;
    [dependent willChangeValueForKey:@"isReady"];
    acquire();
    [dependent->unfinished removeObjectIdenticalTo:op];
    release();
    [dependent didChangeValueForKey:@"isReady"];
    look_and_start(dependent);
}

static void leave_queue(NSOperationQueue *queue, NSOperation *op) {
    if (!op->is_barrier) {
        [queue willChangeValueForKey:@"operations"];
        [queue willChangeValueForKey:@"operationCount"];
    }
    acquire();
    BOOL has_started = op->place == STARTED;
    if (op->place == READY) take_ready(op);
    if (has_started) queue->running--;
    [queue->unsure removeObjectIdenticalTo:op];
    [queue->members removeObjectIdenticalTo:op];
    op->queue = nil;
    [state broadcast];
    release();
    if (!op->is_barrier) {
        [queue didChangeValueForKey:@"operationCount"];
        [queue didChangeValueForKey:@"operations"];
    }
    // swift-corelibs-foundation has the words.
    if (!has_started) NSLog(@"*** %s %p went isFinished=YES without being started by the queue it is in", class_getName([op class]), (__bridge void *)op);
    start_operations(queue);
}

static void end_operation(NSOperation *op) {
    // The queue may be the only one that keeps it, and its methods are still running.
    __autoreleasing NSOperation *kept = op;
    (void)kept;
    acquire();
    BOOL is_first = !op->has_ended;
    op->has_ended = YES;
    NSArray *dependents = is_first ? op->dependents.allObjects : nil;
    NSOperationQueue *queue = op->queue;
    void (^block)(void) = is_first ? op->completion : NULL;
    if (block) op->completion = nil;
    [state broadcast];
    release();
    if (!is_first) return;
    for (NSOperation *dependent in dependents) let_go(dependent, op);
    if (block) dispatch_async(dispatch_get_global_queue(0, 0), block);
    if (queue) leave_queue(queue, op);
}

// A subclass that has its own state tells about it with key-value observing, often through
// other keys that isFinished depends on. The others need no observer.
@interface IdunnOperationObserver : NSObject
@end
@implementation IdunnOperationObserver
- (void)observeValueForKeyPath:(NSString *)path ofObject:(id)object change:(NSDictionary *)change context:(void *)context {
    if ([path isEqual:@"ready"]) return look_and_start(object);
    if ([object isFinished]) end_operation(object);
}
@end
static void watch(NSOperation *op) {
    static IdunnOperationObserver *observer;
    static long once;
    if (!overrides(op, @selector(isFinished)) && !overrides(op, @selector(isReady))) return;
    idunn_once(&once, ^{ observer = [IdunnOperationObserver new]; });
    acquire();
    BOOL was_watched = op->is_watched;
    op->is_watched = YES;
    release();
    if (was_watched) return;
    [op addObserver:observer forKeyPath:@"finished" options:0 context:NULL];
    [op addObserver:observer forKeyPath:@"ready" options:0 context:NULL];
}

// ---- Operations ----

@implementation NSOperation
- (instancetype)init {
    if ((self = [super init])) {
        dependencies = [NSMutableArray array];
        unfinished = [NSMutableArray array];
        _qualityOfService = NSQualityOfServiceDefault;
        _threadPriority = 0.5;
    }
    return self;
}
// Apple names the keys isFinished and so on, but Swift uses the names of the properties.
+ (NSSet *)keyPathsForValuesAffectingValueForKey:(NSString *)key {
    NSSet *paths = [super keyPathsForValuesAffectingValueForKey:key];
    static NSString *const names[] = {@"finished", @"ready", @"executing", @"cancelled", @"asynchronous", @"concurrent"};
    for (size_t i = 0; i < sizeof names / sizeof *names; i++) {
        if ([key isEqual:names[i]]) return [paths setByAddingObject:[@"is" stringByAppendingString:key.capitalizedString]];
    }
    return paths;
}

- (void)start {
    if (self.isFinished) return;
    acquire();
    BOOL may_begin = queue && place == STARTED;
    release();
    if (!may_begin && !self.isReady) refuse([NSString stringWithFormat:@"%@: receiver is not yet ready to execute", self]);
    acquire();
    BOOL had_begun = has_begun;
    has_begun = YES;
    release();
    if (had_begun) refuse([NSString stringWithFormat:@"%@: receiver is already executing", self]);
    BOOL runs = !self.isCancelled;
    if (runs) {
        [self willChangeValueForKey:@"isExecuting"];
        __atomic_store_n(&is_executing, YES, __ATOMIC_RELEASE);
        [self didChangeValueForKey:@"isExecuting"];
        @autoreleasepool {
            [self main];
        }
        [self willChangeValueForKey:@"isExecuting"];
    }
    [self willChangeValueForKey:@"isFinished"];
    __atomic_store_n(&is_finished, YES, __ATOMIC_RELEASE);
    __atomic_store_n(&is_executing, NO, __ATOMIC_RELEASE);
    if (runs) [self didChangeValueForKey:@"isExecuting"];
    [self didChangeValueForKey:@"isFinished"];
    if (self.isFinished) end_operation(self);
}
- (void)main {}

// Apple's pages do not agree about an operation that is in no queue. As in
// swift-corelibs-foundation, it becomes ready here, and finishes when it is started.
- (void)cancel {
    if (self.isFinished) return;
    acquire();
    BOOL was_cancelled = is_cancelled, becomes_ready = unfinished.count != 0;
    release();
    if (was_cancelled) return;
    [self willChangeValueForKey:@"isCancelled"];
    if (becomes_ready) [self willChangeValueForKey:@"isReady"];
    acquire();
    is_cancelled = YES;
    release();
    if (becomes_ready) [self didChangeValueForKey:@"isReady"];
    [self didChangeValueForKey:@"isCancelled"];
    look_and_start(self);
}
- (BOOL)isCancelled { return __atomic_load_n(&is_cancelled, __ATOMIC_ACQUIRE); }
- (BOOL)isExecuting { return __atomic_load_n(&is_executing, __ATOMIC_ACQUIRE); }
- (BOOL)isFinished { return __atomic_load_n(&is_finished, __ATOMIC_ACQUIRE); }
- (BOOL)isAsynchronous { return self.isConcurrent; }
- (BOOL)isConcurrent { return NO; }
- (BOOL)isReady {
    acquire();
    BOOL is_ready = is_cancelled || !unfinished.count;
    release();
    return is_ready;
}

- (void)addDependency:(NSOperation *)op {
    if (!op) refuse(@"-[NSOperation addDependency:]: the operation is nil");
    watch(op);
    BOOL was_finished = op.isFinished;
    acquire();
    BOOL is_new = [dependencies indexOfObjectIdenticalTo:op] == NSNotFound;
    BOOL has_to_wait = is_new && !was_finished && !is_cancelled && !unfinished.count;
    release();
    if (!is_new) return;
    [self willChangeValueForKey:@"dependencies"];
    if (has_to_wait) [self willChangeValueForKey:@"isReady"];
    acquire();
    if ([dependencies indexOfObjectIdenticalTo:op] == NSNotFound) {
        [dependencies addObject:op];
        if (!was_finished && !op->has_ended) {
            [unfinished addObject:op];
            if (!op->dependents) op->dependents = [NSPointerArray weakObjectsPointerArray];
            [op->dependents addPointer:(__bridge void *)self];
        }
    }
    release();
    if (has_to_wait) [self didChangeValueForKey:@"isReady"];
    [self didChangeValueForKey:@"dependencies"];
    look_and_start(self);
}
- (void)removeDependency:(NSOperation *)op {
    if (!op) return;
    [self willChangeValueForKey:@"dependencies"];
    acquire();
    [dependencies removeObjectIdenticalTo:op];
    release();
    [self didChangeValueForKey:@"dependencies"];
    let_go(self, op);
}
- (NSArray *)dependencies {
    acquire();
    NSArray *copy = [dependencies copy];
    release();
    return copy;
}

- (NSOperationQueuePriority)queuePriority {
    acquire();
    NSOperationQueuePriority value = priority;
    release();
    return value;
}
// Apple: another value goes towards the normal one, up to the first constant.
- (void)setQueuePriority:(NSOperationQueuePriority)value {
    if (value > NSOperationQueuePriorityVeryHigh) value = NSOperationQueuePriorityVeryHigh;
    if (value < NSOperationQueuePriorityVeryLow) value = NSOperationQueuePriorityVeryLow;
    acquire();
    BOOL is_ready = queue && place == READY;
    if (is_ready) take_ready(self);
    priority = value / 4 * 4;
    if (is_ready) put_ready(self);
    release();
}
- (void (^)(void))completionBlock {
    acquire();
    void (^block)(void) = completion;
    release();
    return block;
}
- (void)setCompletionBlock:(void (^)(void))block {
    void (^copy)(void) = [block copy];
    watch(self);
    acquire();
    void (^before)(void) = completion; // is let go without the lock
    completion = copy;
    release();
    (void)before;
}
- (void)waitUntilFinished {
    watch(self);
    if (self.isFinished) return;
    acquire();
    while (!has_ended) [state wait];
    release();
}
@end

@implementation NSBlockOperation {
    NSMutableArray *blocks;
}
+ (instancetype)blockOperationWithBlock:(void (^)(void))block {
    NSBlockOperation *op = [self new];
    [op addExecutionBlock:block];
    return op;
}
- (void)addExecutionBlock:(void (^)(void))block {
    if (!block) refuse(@"-[NSBlockOperation addExecutionBlock:]: the block is nil");
    if (self.isExecuting || self.isFinished) refuse(@"blocks cannot be added after the operation has started executing or finished");
    id copy = [block copy];
    acquire();
    if (!blocks) blocks = [NSMutableArray array];
    [blocks addObject:copy];
    release();
}
- (NSArray *)executionBlocks {
    acquire();
    NSArray *copy = blocks ? [blocks copy] : @[];
    release();
    return copy;
}
- (void)main {
    NSArray *all = self.executionBlocks;
    if (all.count == 1) return ((void (^)(void))all[0])();
    dispatch_apply(all.count, dispatch_get_global_queue(0, 0), ^(size_t index) {
        @autoreleasepool {
            ((void (^)(void))all[index])();
        }
    });
}
@end

@implementation NSInvocationOperation {
    id result;
    NSException *exception;
}
- (instancetype)initWithInvocation:(NSInvocation *)invocation {
    if (!invocation) return nil;
    if ((self = [super init])) {
        _invocation = invocation;
        [invocation retainArguments];
    }
    return self;
}
- (instancetype)initWithTarget:(id)target selector:(SEL)selector object:(id)object {
    NSMethodSignature *signature = [target methodSignatureForSelector:selector];
    if (!signature) return nil;
    NSInvocation *invocation = [NSInvocation invocationWithMethodSignature:signature];
    invocation.target = target;
    invocation.selector = selector;
    if (signature.numberOfArguments > 2) [invocation setArgument:&object atIndex:2];
    return [self initWithInvocation:invocation];
}
- (void)main {
    @try {
        [_invocation invoke];
    } @catch (NSException *caught) {
        exception = caught;
        return;
    }
    NSMethodSignature *signature = _invocation.methodSignature;
    const char *type = signature.methodReturnType;
    if (!signature.methodReturnLength) return;
    if (type[0] == '@' || type[0] == '#') {
        __unsafe_unretained id object = nil;
        [_invocation getReturnValue:&object];
        result = object;
    } else {
        void *value = idunn_allocate(signature.methodReturnLength);
        [_invocation getReturnValue:value];
        result = [NSValue valueWithBytes:value objCType:type];
        free(value);
    }
}
- (id)result {
    if (self.isCancelled) [NSException raise:NSInvocationOperationCancelledException format:@"%@: the operation was cancelled", self];
    if (!self.isFinished) return nil;
    if (exception) @throw exception;
    if (!_invocation.methodSignature.methodReturnLength) {
        [NSException raise:NSInvocationOperationVoidResultException format:@"%@: the method returns nothing", self];
    }
    return result;
}
@end

// ---- Queues ----

@implementation NSOperationQueue
- (instancetype)init {
    if ((self = [super init])) {
        members = [NSMutableArray array];
        unsure = [NSMutableArray array];
        for (unsigned i = 0; i < PRIORITIES; i++) ready[i] = [NSMutableArray array];
        limit = NSOperationQueueDefaultMaxConcurrentOperationCount;
        // Apple's page says "background" for the default, its open source this.
        quality = NSQualityOfServiceDefault;
        name = [NSString stringWithFormat:@"NSOperationQueue %p", (__bridge void *)self];
    }
    return self;
}
+ (NSOperationQueue *)mainQueue {
    static NSOperationQueue *queue;
    static long once;
    idunn_once(&once, ^{
        NSOperationQueue *made = [[NSOperationQueue alloc] init];
        made->is_main = YES;
        made->limit = 1;
        made->quality = NSQualityOfServiceUserInteractive;
        made->name = @"NSOperationQueue Main Queue";
        queue = made;
    });
    return queue;
}
+ (NSOperationQueue *)currentQueue {
    acquire(); // makes the key
    release();
    NSOperationQueue *queue = (__bridge id)pthread_getspecific(current_key);
    return queue || ![NSThread isMainThread] ? queue : [self mainQueue];
}
+ (NSSet *)keyPathsForValuesAffectingValueForKey:(NSString *)key {
    NSSet *paths = [super keyPathsForValuesAffectingValueForKey:key];
    return [key isEqual:@"isSuspended"] ? [paths setByAddingObject:@"suspended"] : paths;
}

- (void)add:(NSArray *)ops asBarrier:(BOOL)is_barrier {
    BOOL can_be_added = YES;
    for (NSOperation *op in ops) {
        watch(op);
        if (op.isExecuting || op.isFinished) can_be_added = NO;
    }
    acquire();
    NSUInteger taken = 0;
    for (; can_be_added && taken < ops.count; taken++) {
        NSOperation *op = ops[taken];
        if (op->queue || op->has_begun || op->has_ended) break;
        op->queue = self;
        op->place = WAITING;
        op->is_barrier = is_barrier;
    }
    can_be_added = can_be_added && taken == ops.count;
    for (NSUInteger i = 0; !can_be_added && i < taken; i++) ((NSOperation *)ops[i])->queue = nil;
    release();
    if (!can_be_added) refuse(@"operations finished, executing or already in a queue cannot be enqueued");

    if (!is_barrier) {
        [self willChangeValueForKey:@"operations"];
        [self willChangeValueForKey:@"operationCount"];
    }
    acquire();
    if (is_barrier) era++;
    for (NSOperation *op in ops) {
        op->number = ++last_number;
        op->era = era;
        if (op->queue == self) [members addObject:op]; // and has not ended meanwhile
    }
    if (is_barrier) era++;
    release();
    if (!is_barrier) {
        [self didChangeValueForKey:@"operationCount"];
        [self didChangeValueForKey:@"operations"];
    }
    for (NSOperation *op in ops) look(op);
    start_operations(self);
}
- (void)addOperation:(NSOperation *)op {
    if (!op) refuse(@"-[NSOperationQueue addOperation:]: the operation is nil");
    [self add:@[ op ] asBarrier:NO];
}
- (void)addOperations:(NSArray *)ops waitUntilFinished:(BOOL)waits {
    NSArray *copy = [ops copy];
    if (copy.count) [self add:copy asBarrier:NO];
    for (NSOperation *op in waits ? copy : nil) [op waitUntilFinished];
}
- (void)addOperationWithBlock:(void (^)(void))block {
    [self addOperation:[NSBlockOperation blockOperationWithBlock:block]];
}
- (void)addBarrierBlock:(void (^)(void))block {
    [self add:@[ [NSBlockOperation blockOperationWithBlock:block] ] asBarrier:YES];
}

- (NSArray *)membersWithBarriers:(BOOL)has_barriers {
    NSMutableArray *found = [NSMutableArray array];
    acquire();
    for (NSOperation *op in members) {
        if (has_barriers || !op->is_barrier) [found addObject:op];
    }
    release();
    return found;
}
- (NSArray *)operations { return [[self membersWithBarriers:NO] copy]; }
- (NSUInteger)operationCount { return [self membersWithBarriers:NO].count; }
- (void)cancelAllOperations {
    for (NSOperation *op in [self membersWithBarriers:YES]) [op cancel];
}
- (void)waitUntilAllOperationsAreFinished {
    acquire();
    while (members.count) [state wait];
    release();
}

// The main queue keeps its values, as in swift-corelibs-foundation.
- (NSInteger)maxConcurrentOperationCount {
    acquire();
    NSInteger value = limit;
    release();
    return value;
}
- (void)setMaxConcurrentOperationCount:(NSInteger)count {
    if (count < 0 && count != NSOperationQueueDefaultMaxConcurrentOperationCount) refuse([NSString stringWithFormat:@"count (%ld) cannot be negative", (long)count]);
    if (is_main) return;
    acquire();
    limit = count;
    release();
    start_operations(self);
}
- (BOOL)isSuspended {
    acquire();
    BOOL value = is_suspended;
    release();
    return value;
}
- (void)setSuspended:(BOOL)value {
    if (is_main) return;
    acquire();
    is_suspended = value;
    release();
    if (!value) start_operations(self);
}
- (NSString *)name {
    acquire();
    NSString *value = name;
    release();
    return value;
}
- (void)setName:(NSString *)value {
    if (is_main) return;
    NSString *copy = value ? [value copy] : @"";
    acquire();
    name = copy;
    own_target = nil; // the next one gets the new name
    release();
}
- (NSQualityOfService)qualityOfService {
    acquire();
    NSQualityOfService value = quality;
    release();
    return value;
}
- (void)setQualityOfService:(NSQualityOfService)value {
    if (is_main) return;
    acquire();
    quality = value;
    own_target = nil;
    release();
}
- (id)underlyingQueue {
    if (is_main) return (__bridge id)(void *)_dispatch_main_q;
    acquire();
    id value = target;
    release();
    return value;
}
- (void)setUnderlyingQueue:(id)value {
    if (is_main) return;
    acquire();
    BOOL is_empty = !members.count;
    if (is_empty) target = value;
    release();
    if (!is_empty) refuse(@"operation queue must be empty in order to change underlying dispatch queue");
}
@end
