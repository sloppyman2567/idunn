// Command queues and command buffers.
//
// Handlers are the program's code, so they run in a thread of the guest. A
// queue starts it for its first command buffer with handlers, and it waits for
// one buffer after the other.
#include "Host.h"

int pthread_create(void **thread, const void *attributes, void *(*start)(void *), void *argument);
int pthread_detach(void *thread);
void *pthread_self(void);
struct mutex {
    long signature;
    char opaque[56];
};
struct condition {
    long signature;
    char opaque[40];
};
int pthread_mutex_init(struct mutex *mutex, const void *attributes);
int pthread_mutex_lock(struct mutex *mutex);
int pthread_mutex_unlock(struct mutex *mutex);
int pthread_mutex_destroy(struct mutex *mutex);
int pthread_cond_init(struct condition *condition, const void *attributes);
int pthread_cond_wait(struct condition *condition, struct mutex *mutex);
int pthread_cond_broadcast(struct condition *condition);
int pthread_cond_destroy(struct condition *condition);

@class BragiCommands;

// The thread of a queue. It does not keep the queue itself, and ends with it.
@interface BragiHandlerThread : NSObject {
    @package
    struct mutex mutex;
    struct condition changed;
    NSMutableArray *waiting;
    void *thread;
    BOOL has_started, ends;
}
- (void)add:(BragiCommands *)commands;
- (void)waitFor:(BragiCommands *)commands scheduled:(BOOL)only_scheduled;
- (void)end;
@end

@interface BragiQueue () {
    @package
    BragiHandlerThread *handlers;
}
@end

@interface BragiCommands : BragiObject <MTLCommandBuffer> {
    @package
    BragiQueue *queue;
    NSMutableArray *scheduled, *completed;
    // Changed with the mutex of the queue's thread.
    BOOL is_enqueued, is_committed, ran_scheduled, ran_completed;
    BOOL is_unretained;
}
@end

@implementation BragiHandlerThread
- (instancetype)init {
    if ((self = [super init])) {
        pthread_mutex_init(&mutex, NULL);
        pthread_cond_init(&changed, NULL);
        waiting = [NSMutableArray array];
    }
    return self;
}
- (void)dealloc {
    pthread_mutex_destroy(&mutex);
    pthread_cond_destroy(&changed);
}
// The next command buffer, or nil at the end.
- (BragiCommands *)next {
    pthread_mutex_lock(&mutex);
    while (!waiting.count && !ends) pthread_cond_wait(&changed, &mutex);
    BragiCommands *commands = waiting.firstObject;
    if (commands) [waiting removeObjectAtIndex:0];
    pthread_mutex_unlock(&mutex);
    return commands;
}
- (void)run:(NSArray *)blocks of:(BragiCommands *)commands flag:(BOOL *)flag {
    for (MTLCommandBufferHandler handler in blocks) handler(commands);
    pthread_mutex_lock(&mutex);
    *flag = YES;
    pthread_cond_broadcast(&changed);
    pthread_mutex_unlock(&mutex);
}
static void *run_handlers(void *argument) {
    BragiHandlerThread *self = (__bridge_transfer BragiHandlerThread *)argument;
    for (BOOL goes_on = YES; goes_on;) {
        @autoreleasepool {
            BragiCommands *commands = [self next];
            if ((goes_on = commands != nil)) {
                [self run:commands->scheduled of:commands flag:&commands->ran_scheduled];
                HOST(bragi_wait, commands->host);
                [self run:commands->completed of:commands flag:&commands->ran_completed];
                // Handlers can hold the buffer that holds them.
                commands->scheduled = commands->completed = nil;
            }
        }
    }
    return NULL;
}
- (void)add:(BragiCommands *)commands {
    pthread_mutex_lock(&mutex);
    [waiting addObject:commands];
    if (!has_started) {
        void *argument = (__bridge_retained void *)self;
        has_started = !pthread_create(&thread, NULL, run_handlers, argument);
        if (has_started) {
            pthread_detach(thread);
        } else {
            (void)(__bridge_transfer id)argument;
        }
    }
    pthread_cond_broadcast(&changed);
    pthread_mutex_unlock(&mutex);
}
- (void)waitFor:(BragiCommands *)commands scheduled:(BOOL)only_scheduled {
    pthread_mutex_lock(&mutex);
    // A handler must not wait for itself.
    if (has_started && pthread_self() != thread) {
        while (!(only_scheduled ? commands->ran_scheduled : commands->ran_completed)) pthread_cond_wait(&changed, &mutex);
    }
    pthread_mutex_unlock(&mutex);
}
- (void)end {
    pthread_mutex_lock(&mutex);
    ends = YES;
    pthread_cond_broadcast(&changed);
    pthread_mutex_unlock(&mutex);
}
@end

// ---- Queues ----

@implementation BragiQueue
- (instancetype)initWithHost:(object)number device:(BragiDevice *)owner {
    if ((self = [super initWithHost:number device:owner])) handlers = [BragiHandlerThread new];
    return self;
}
- (void)dealloc {
    [handlers end];
}
- (id<MTLCommandBuffer>)commandBuffer {
    BragiCommands *commands = [[BragiCommands alloc] initWithHost:HOST(bragi_commands, host) device:device];
    if (commands) commands->queue = self;
    return commands;
}
// The host keeps what a command buffer uses in any case.
- (id<MTLCommandBuffer>)commandBufferWithUnretainedReferences {
    BragiCommands *commands = (BragiCommands *)[self commandBuffer];
    if (commands) commands->is_unretained = YES;
    return commands;
}
- (id<MTLCommandBuffer>)commandBufferWithDescriptor:(id)descriptor {
    return [self commandBuffer];
}
- (void)insertDebugCaptureBoundary {
}
@end

// ---- Command buffers ----

@implementation BragiCommands
- (void)dealloc {
    HOST(bragi_release, host);
    host = 0;
    // It may have been the last to use some buffers.
    bragi_free_memory();
}
- (id<MTLCommandQueue>)commandQueue {
    return queue;
}
- (BOOL)retainedReferences {
    return !is_unretained;
}
- (NSError *)error {
    return nil;
}
- (MTLCommandBufferStatus)status {
    if (is_committed) return HOST(bragi_is_complete, host) ? MTLCommandBufferStatusCompleted : MTLCommandBufferStatusScheduled;
    return is_enqueued ? MTLCommandBufferStatusEnqueued : MTLCommandBufferStatusNotEnqueued;
}
- (void)enqueue {
    if (is_enqueued) return;
    is_enqueued = YES;
    HOST(bragi_enqueue, host);
}
- (void)commit {
    if (is_committed) [NSException raise:NSInternalInconsistencyException format:@"a command buffer was committed twice"];
    is_enqueued = is_committed = YES;
    HOST(bragi_commit, host);
    if (scheduled || completed) [queue->handlers add:self];
}
// Pictures are shown as soon as they are ready.
- (void)presentDrawable:(id<MTLDrawable>)drawable {
    [drawable idunnPresentWith:self];
}
- (void)presentDrawable:(id<MTLDrawable>)drawable atTime:(double)seconds {
    [self presentDrawable:drawable];
}
- (void)presentDrawable:(id<MTLDrawable>)drawable afterMinimumDuration:(double)seconds {
    [self presentDrawable:drawable];
}
- (void)checkForHandler {
    if (is_committed) [NSException raise:NSInternalInconsistencyException format:@"a handler was added after the commit"];
}
- (void)addScheduledHandler:(MTLCommandBufferHandler)handler {
    [self checkForHandler];
    if (!scheduled) scheduled = [NSMutableArray array];
    [scheduled addObject:[handler copy]];
}
- (void)addCompletedHandler:(MTLCommandBufferHandler)handler {
    [self checkForHandler];
    if (!completed) completed = [NSMutableArray array];
    [completed addObject:[handler copy]];
}
- (void)waitUntilScheduled {
    if (scheduled || completed) [queue->handlers waitFor:self scheduled:YES];
}
- (void)waitUntilCompleted {
    HOST(bragi_wait, host);
    if (scheduled || completed) [queue->handlers waitFor:self scheduled:NO];
}
- (id<MTLRenderCommandEncoder>)renderCommandEncoderWithDescriptor:(MTLRenderPassDescriptor *)descriptor {
    struct bragi_render_pass pass;
    bragi_fill_pass(descriptor, &pass);
    return [[BragiRenderEncoder alloc] initWithHost:HOST(bragi_render, host, IN(pass)) device:device];
}
- (id<MTLComputeCommandEncoder>)computeCommandEncoder {
    return [self computeCommandEncoderWithDispatchType:0];
}
- (id<MTLComputeCommandEncoder>)computeCommandEncoderWithDispatchType:(NSUInteger)type {
    BragiComputeEncoder *encoder = [[BragiComputeEncoder alloc] initWithHost:HOST(bragi_compute, host, type) device:device];
    if (encoder) encoder->type = type;
    return encoder;
}
- (id<MTLBlitCommandEncoder>)blitCommandEncoder {
    return [[BragiBlitEncoder alloc] initWithHost:HOST(bragi_blit, host) device:device];
}
- (void)pushDebugGroup:(NSString *)text {
}
- (void)popDebugGroup {
}
@end
