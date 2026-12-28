// NSOperation and NSOperationQueue, as Apple's pages about them describe it. Returns 42, or
// 1 after printing the line of the check that failed.
#include "../Source/Frameworks/Foundation/Foundation.h"

int printf(const char *pattern, ...);
id dispatch_queue_create(const char *label, id attribute) __attribute__((ns_returns_retained));
id dispatch_get_global_queue(long identifier, unsigned long flags);
void dispatch_async(id queue, void (^block)(void));
void dispatch_apply(size_t count, id queue, void (^block)(size_t index));
extern char _dispatch_main_q[];

#define CHECK(...)                                                                                 \
    if (!(__VA_ARGS__)) return __LINE__
#define THROWN(statement)                                                                          \
    ({                                                                                             \
        NSString *name = nil;                                                                      \
        @try {                                                                                     \
            statement;                                                                             \
        } @catch (NSException * exception) { name = exception.name; }                              \
        name;                                                                                      \
    })
// Looking at a weak variable can keep the object until a pool ends, so each look has one.
#define SOON(...)                                                                                  \
    ({                                                                                             \
        BOOL is_so = NO;                                                                           \
        for (int i = 0; i < 2000 && !is_so; i++) {                                                 \
            if (i) [NSThread sleepForTimeInterval:0.005];                                          \
            @autoreleasepool {                                                                     \
                is_so = (__VA_ARGS__);                                                             \
            }                                                                                      \
        }                                                                                          \
        is_so;                                                                                     \
    })
#define ADD(number) __atomic_add_fetch(&(number), 1, __ATOMIC_SEQ_CST)
#define READ(number) __atomic_load_n(&(number), __ATOMIC_SEQ_CST)

static NSMutableArray *notes;
static void note(id value) {
    @synchronized(notes) {
        [notes addObject:value];
    }
}
static NSArray *take_notes(void) {
    @synchronized(notes) {
        NSArray *copy = [notes copy];
        [notes removeAllObjects];
        return copy;
    }
}
static NSBlockOperation *noting(id value) {
    return [NSBlockOperation blockOperationWithBlock:^{ note(value); }];
}

@interface Watcher : NSObject
@end
@implementation Watcher
- (void)observeValueForKeyPath:(NSString *)path ofObject:(id)object change:(NSDictionary *)change context:(void *)context {
    note([NSString stringWithFormat:@"%@=%@", path, [change valueForKey:@"new"]]);
}
@end

// An asynchronous operation as many programs have it: its state is one key of its own, and
// the documented ones depend on that.
@interface Download : NSOperation
@property(copy) NSString *state;
@end
@implementation Download
+ (NSSet *)keyPathsForValuesAffectingIsExecuting { return [NSSet setWithObject:@"state"]; }
+ (NSSet *)keyPathsForValuesAffectingIsFinished { return [NSSet setWithObject:@"state"]; }
- (BOOL)isAsynchronous { return YES; }
- (BOOL)isExecuting { return [self.state isEqual:@"runs"]; }
- (BOOL)isFinished { return [self.state isEqual:@"over"]; }
- (void)start {
    if (self.isCancelled) {
        self.state = @"over";
        return;
    }
    self.state = @"runs";
    dispatch_async(dispatch_get_global_queue(0, 0), ^{
        [NSThread sleepForTimeInterval:0.02];
        note(@"download");
        self.state = @"over";
    });
}
@end
// This one says itself when it is ready.
@interface Gate : NSOperation {
    @public
    BOOL is_open;
}
@end
@implementation Gate
- (BOOL)isReady { return is_open && super.isReady; }
- (void)main { note(@"gate"); }
@end

@interface Calls : NSObject
@end
@implementation Calls
- (id)twice:(NSString *)text { return [text stringByAppendingString:text]; }
- (int)number { return 7; }
- (void)nothing {}
- (id)fails:(id)object { [NSException raise:@"Failure" format:@"%@", object]; return nil; }
@end

static int check_operations(void) {
    Watcher *watcher = [Watcher new];
    NSOperation *op = noting(@"a");
    CHECK(op.isReady && !op.isFinished && !op.isExecuting && !op.isCancelled && !op.isAsynchronous && !op.isConcurrent);
    CHECK(op.queuePriority == NSOperationQueuePriorityNormal && op.qualityOfService == NSQualityOfServiceDefault && !op.name);
    // Other values go towards the normal one.
    int given[] = {10, 7, 3, -1, -5, -10}, kept[] = {8, 4, 0, 0, -4, -8};
    for (int i = 0; i < 6; i++) {
        op.queuePriority = (NSOperationQueuePriority)given[i];
        CHECK(op.queuePriority == kept[i]);
    }
    for (NSString *key in @[ @"isExecuting", @"isFinished", @"finished" ]) [op addObserver:watcher forKeyPath:key options:NSKeyValueObservingOptionNew context:NULL];
    __block int completions = 0;
    op.completionBlock = ^{ ADD(completions); };
    [op start];
    NSArray *told = take_notes();
    CHECK([told[0] isEqual:@"isExecuting=1"] && [told[1] isEqual:@"a"] && [told[2] isEqual:@"isExecuting=0"]);
    CHECK(told.count == 5 && [told containsObject:@"isFinished=1"] && [told containsObject:@"finished=1"]);
    CHECK(op.isFinished && !op.isExecuting && !op.completionBlock);
    [op start]; // does nothing
    CHECK(!take_notes().count && SOON(READ(completions) == 1));

    // Dependencies.
    NSOperation *first = noting(@"first"), *second = noting(@"second");
    [second addObserver:watcher forKeyPath:@"isReady" options:NSKeyValueObservingOptionNew context:NULL];
    [second addDependency:first];
    [second addDependency:first];
    CHECK([second.dependencies isEqual:@[ first ]] && !second.isReady);
    CHECK([THROWN([second start]) isEqual:NSInvalidArgumentException]);
    [first start];
    CHECK(second.isReady && second.dependencies.count == 1);
    CHECK([take_notes() isEqual:(@[ @"isReady=0", @"first", @"isReady=1" ])]);
    [second removeDependency:first];
    CHECK(!second.dependencies.count);
    [second start];
    CHECK([take_notes() isEqual:@[ @"second" ]]);

    // Cancelled before the start, so `main` does not run, and what it waits for does not matter.
    NSOperation *cancelled = noting(@"never");
    [cancelled addDependency:[NSOperation new]];
    CHECK(!cancelled.isReady);
    [cancelled cancel];
    CHECK(cancelled.isCancelled && cancelled.isReady);
    [cancelled start];
    CHECK(cancelled.isFinished && !take_notes().count);
    [op cancel]; // has finished
    CHECK(!op.isCancelled);

    __block int blocks = 0;
    NSBlockOperation *many = [NSBlockOperation new];
    for (int i = 0; i < 20; i++) [many addExecutionBlock:^{ ADD(blocks); }];
    CHECK(many.executionBlocks.count == 20);
    [many start];
    CHECK(blocks == 20 && [THROWN([many addExecutionBlock:^{}]) isEqual:NSInvalidArgumentException]);

    Calls *calls = [Calls new];
    NSInvocationOperation *call = [[NSInvocationOperation alloc] initWithTarget:calls selector:@selector(twice:) object:@"ab"];
    CHECK(!call.result);
    [call start];
    CHECK([call.result isEqual:@"abab"]);
    call = [[NSInvocationOperation alloc] initWithTarget:calls selector:@selector(number) object:nil];
    [call start];
    int number = 0;
    [call.result getValue:&number];
    CHECK(number == 7);
    call = [[NSInvocationOperation alloc] initWithTarget:calls selector:@selector(nothing) object:nil];
    [call start];
    CHECK([THROWN(call.result) isEqual:NSInvocationOperationVoidResultException]);
    call = [[NSInvocationOperation alloc] initWithTarget:calls selector:@selector(fails:) object:@"x"];
    [call start];
    CHECK([THROWN(call.result) isEqual:@"Failure"]);
    call = [[NSInvocationOperation alloc] initWithTarget:calls selector:@selector(number) object:nil];
    [call cancel];
    CHECK([THROWN(call.result) isEqual:NSInvocationOperationCancelledException]);
    CHECK(![[NSInvocationOperation alloc] initWithTarget:calls selector:@selector(sleepUntilDate:) object:nil]);
    return 0;
}

static int check_queues(void) {
    NSOperationQueue *queue = [NSOperationQueue new];
    CHECK(queue.maxConcurrentOperationCount == NSOperationQueueDefaultMaxConcurrentOperationCount && !queue.isSuspended);
    CHECK(!queue.operationCount && !queue.underlyingQueue && queue.name.length);
    CHECK([THROWN(queue.maxConcurrentOperationCount = -2) isEqual:NSInvalidArgumentException]);
    [queue waitUntilAllOperationsAreFinished];

    // One at a time, by priority and then in the order of adding.
    queue.maxConcurrentOperationCount = 1;
    queue.suspended = YES;
    int priorities[] = {0, -8, 8, 0, 4, 8, -4};
    NSOperation *last = nil;
    for (int i = 0; i < 7; i++) {
        last = noting(@(i));
        last.queuePriority = (NSOperationQueuePriority)priorities[i];
        [queue addOperation:last];
    }
    NSOperation *late = noting(@"late");
    [queue addOperation:late];
    late.queuePriority = NSOperationQueuePriorityVeryHigh;
    [NSThread sleepForTimeInterval:0.02];
    CHECK(queue.operationCount == 8 && queue.operations[6] == last && !take_notes().count);
    CHECK([THROWN([queue addOperation:last]) isEqual:NSInvalidArgumentException]);
    CHECK([THROWN([[NSOperationQueue new] addOperation:last]) isEqual:NSInvalidArgumentException]);
    CHECK([THROWN(queue.underlyingQueue = dispatch_get_global_queue(0, 0)) isEqual:NSInvalidArgumentException]);
    queue.suspended = NO;
    [queue waitUntilAllOperationsAreFinished];
    CHECK([take_notes() isEqual:(@[ @2, @5, @"late", @4, @0, @3, @6, @1 ])]);
    CHECK([THROWN([queue addOperation:last]) isEqual:NSInvalidArgumentException] && !queue.operationCount);
    // None of them is added if one cannot be.
    NSOperation *fresh = noting(@"fresh");
    CHECK([THROWN([queue addOperations:(@[ fresh, last ]) waitUntilFinished:NO]) isEqual:NSInvalidArgumentException]);
    CHECK([THROWN([queue addOperations:(@[ fresh, fresh ]) waitUntilFinished:NO]) isEqual:NSInvalidArgumentException]);
    [queue addOperations:@[ fresh ] waitUntilFinished:YES];
    CHECK(fresh.isFinished && [take_notes() isEqual:@[ @"fresh" ]]);

    // As many at once as it may, and no more.
    NSOperationQueue *wide = [NSOperationQueue new];
    wide.maxConcurrentOperationCount = 3;
    __block int running = 0, most = 0, done = 0;
    for (int i = 0; i < 30; i++) {
        [wide addOperationWithBlock:^{
            int now = ADD(running);
            @synchronized(wide) {
                if (now > most) most = now;
            }
            [NSThread sleepForTimeInterval:0.003];
            __atomic_sub_fetch(&running, 1, __ATOMIC_SEQ_CST);
            ADD(done);
        }];
    }
    [wide waitUntilAllOperationsAreFinished];
    CHECK(done == 30 && most > 1 && most <= 3);

    // Dependencies between queues, which hold an operation back but not those after it.
    NSOperation *a = noting(@"a"), *b = noting(@"b"), *c = noting(@"c");
    [b addDependency:a];
    [queue addOperations:@[ b, c ] waitUntilFinished:NO];
    [c waitUntilFinished];
    CHECK([take_notes() isEqual:@[ @"c" ]]);
    [wide addOperation:a];
    [b waitUntilFinished];
    CHECK([take_notes() isEqual:(@[ @"a", @"b" ])]);

    // A cancelled operation still leaves through its start.
    NSOperation *blocked = noting(@"never");
    [blocked addDependency:[NSOperation new]];
    __block int completions = 0;
    blocked.completionBlock = ^{ ADD(completions); };
    [queue addOperation:blocked];
    [queue cancelAllOperations];
    [queue waitUntilAllOperationsAreFinished];
    CHECK(blocked.isFinished && blocked.isCancelled && !take_notes().count && SOON(READ(completions) == 1));

    // The barrier comes after all before it, and before all after it.
    for (int i = 0; i < 6; i++) [wide addOperation:noting(@"before")];
    [wide addBarrierBlock:^{ note(@"barrier"); }];
    NSOperation *urgent = noting(@"after");
    urgent.queuePriority = NSOperationQueuePriorityVeryHigh;
    [wide addOperation:urgent];
    [wide waitUntilAllOperationsAreFinished];
    NSArray *order = take_notes();
    CHECK(order.count == 8 && [order[6] isEqual:@"barrier"] && [order[7] isEqual:@"after"]);

    // The queue that runs the code.
    __block NSOperationQueue *seen = nil;
    [queue addOperations:@[ [NSBlockOperation blockOperationWithBlock:^{ seen = NSOperationQueue.currentQueue; }] ] waitUntilFinished:YES];
    CHECK(seen == queue && NSOperationQueue.currentQueue == NSOperationQueue.mainQueue);

    Watcher *watcher = [Watcher new];
    [queue addObserver:watcher forKeyPath:@"operationCount" options:NSKeyValueObservingOptionNew context:NULL];
    [queue addObserver:watcher forKeyPath:@"isSuspended" options:NSKeyValueObservingOptionNew context:NULL];
    queue.suspended = YES;
    [queue addOperation:[NSOperation new]];
    queue.suspended = NO;
    CHECK(SOON(notes.count == 4) && [take_notes() isEqual:(@[ @"isSuspended=1", @"operationCount=1", @"isSuspended=0", @"operationCount=0" ])]);
    [queue removeObserver:watcher forKeyPath:@"operationCount"];
    [queue removeObserver:watcher forKeyPath:@"isSuspended"];

    NSOperationQueue *under = [NSOperationQueue new];
    id serial = dispatch_queue_create("serial", nil);
    under.underlyingQueue = serial;
    CHECK(under.underlyingQueue == serial);
    for (int i = 0; i < 50; i++) [under addOperation:noting(@(i))];
    [under waitUntilAllOperationsAreFinished];
    order = take_notes();
    for (int i = 0; i < 50; i++) CHECK([order[(NSUInteger)i] isEqual:@(i)]);
    return 0;
}

static int check_own_states(void) {
    NSOperationQueue *queue = [NSOperationQueue new];
    queue.maxConcurrentOperationCount = 1;
    __block int completions = 0;
    __weak NSOperation *gone;
    @autoreleasepool {
        Download *download = [Download new];
        gone = download;
        download.completionBlock = ^{ ADD(completions); };
        NSOperation *after = noting(@"after");
        [after addDependency:download];
        [queue addOperation:after];
        [queue addOperation:download];
        [after waitUntilFinished];
        CHECK([take_notes() isEqual:(@[ @"download", @"after" ])]);
        [queue waitUntilAllOperationsAreFinished];
        CHECK(!queue.operationCount);
    }
    CHECK(SOON(READ(completions) == 1) && SOON(!gone));
    // Nobody but the queue keeps these.
    for (int i = 0; i < 20; i++) {
        @autoreleasepool {
            [queue addOperation:[Download new]];
        }
    }
    [queue waitUntilAllOperationsAreFinished];
    CHECK(take_notes().count == 20);

    Gate *gate = [Gate new];
    [queue addOperation:gate];
    [queue addOperations:@[ noting(@"other") ] waitUntilFinished:YES];
    CHECK([take_notes() isEqual:@[ @"other" ]] && !gate.isFinished);
    [gate willChangeValueForKey:@"isReady"];
    gate->is_open = YES;
    [gate didChangeValueForKey:@"isReady"];
    [gate waitUntilFinished];
    CHECK([take_notes() isEqual:@[ @"gate" ]]);
    return 0;
}

static int check_main_queue(void) {
    NSOperationQueue *main = NSOperationQueue.mainQueue;
    CHECK(main == NSOperationQueue.mainQueue && main.maxConcurrentOperationCount == 1);
    CHECK((__bridge void *)main.underlyingQueue == _dispatch_main_q);
    __block BOOL was_main = NO;
    dispatch_async(dispatch_get_global_queue(0, 0), ^{
        [main addOperationWithBlock:^{ was_main = [NSThread isMainThread] && NSOperationQueue.currentQueue == main; }];
    });
    NSDate *limit = [NSDate dateWithTimeIntervalSinceNow:10];
    while (!was_main && limit.timeIntervalSinceNow > 0) [[NSRunLoop currentRunLoop] runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.05]];
    CHECK(was_main);

    // Notifications can go to a queue.
    NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
    NSOperationQueue *queue = [NSOperationQueue new];
    __block NSOperationQueue *seen = nil;
    id token = [center addObserverForName:@"News" object:nil queue:queue usingBlock:^(NSNotification *notification) { seen = NSOperationQueue.currentQueue; }];
    [center postNotificationName:@"News" object:nil];
    CHECK(seen == queue);
    [center removeObserver:token];
    token = [center addObserverForName:@"News" object:nil queue:main usingBlock:^(NSNotification *notification) { seen = NSOperationQueue.currentQueue; }];
    [center postNotificationName:@"News" object:nil]; // from the main thread, so it cannot wait for that
    CHECK(seen == main);
    [center removeObserver:token];
    return 0;
}

// A queue goes when the program lets it go and the last operation is over.
static int check_end_of_queue(void) {
    // In one line, clang would make only the first one weak.
    __weak NSOperationQueue *gone;
    __weak NSOperationQueue *busy;
    @autoreleasepool {
        NSOperationQueue *queue = [NSOperationQueue new], *other = [NSOperationQueue new];
        gone = queue;
        busy = other;
        for (int i = 0; i < 20; i++) [queue addOperation:noting(@(i))];
        [queue waitUntilAllOperationsAreFinished];
        [other addOperationWithBlock:^{ [NSThread sleepForTimeInterval:0.05]; note(@"late"); }];
    }
    CHECK(SOON(!gone) && SOON(!busy) && take_notes().count == 21);
    return 0;
}

// Many threads add, cancel, suspend and depend at once, and nothing gets lost.
static int check_many(void) {
    NSOperationQueue *one = [NSOperationQueue new], *two = [NSOperationQueue new];
    two.maxConcurrentOperationCount = 2;
    // Not __block: several threads would move them from the stack at once (libclosure runtime.cpp).
    static int ran, ended;
    dispatch_apply(8, dispatch_get_global_queue(0, 0), ^(size_t thread) {
        NSOperation *before = nil;
        for (int i = 0; i < 100; i++) {
            @autoreleasepool {
                NSOperation *op = i % 10 == 9 ? [Download new] : [NSBlockOperation blockOperationWithBlock:^{ ADD(ran); }];
                op.completionBlock = ^{ ADD(ended); };
                if (before && i % 3) [op addDependency:before];
                [(i % 2 ? one : two) addOperation:op];
                if (i % 7 == 0) [op cancel];
                if (i % 25 == 0) one.suspended = !one.isSuspended;
                before = op;
            }
        }
    });
    one.suspended = NO;
    [one waitUntilAllOperationsAreFinished];
    [two waitUntilAllOperationsAreFinished];
    CHECK(SOON(READ(ended) == 800) && !one.operationCount && !two.operationCount);
    CHECK(ran <= 720 && ran >= 720 - 8 * 15);
    take_notes();
    return 0;
}

int main(void) {
    @autoreleasepool {
        notes = [NSMutableArray array];
        int line = check_operations();
        if (!line) line = check_queues();
        if (!line) line = check_own_states();
        if (!line) line = check_main_queue();
        if (!line) line = check_end_of_queue();
        if (!line) line = check_many();
        if (line) printf("line %d: %s\n", line, notes.description.UTF8String);
        return line ? 1 : 42;
    }
}
