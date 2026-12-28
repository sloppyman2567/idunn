// NSNotification and its center.
#include "Foundation.h"

@implementation NSNotification
+ (instancetype)notificationWithName:(NSString *)name object:(id)object {
    return [[self alloc] initWithName:name object:object userInfo:nil];
}
+ (instancetype)notificationWithName:(NSString *)name object:(id)object userInfo:(NSDictionary *)info {
    return [[self alloc] initWithName:name object:object userInfo:info];
}
- (instancetype)initWithName:(NSString *)name object:(id)object userInfo:(NSDictionary *)info {
    if ((self = [super init])) {
        _name = [name copy];
        _object = object;
        _userInfo = [info copy];
    }
    return self;
}
- (BOOL)isEqual:(id)object {
    if (![object isKindOfClass:[NSNotification class]]) return NO;
    NSNotification *other = object;
    return (_name == other.name || [_name isEqual:other.name]) && (_object == other.object || [_object isEqual:other.object]) &&
           (_userInfo == other.userInfo || [_userInfo isEqual:other.userInfo]);
}
- (NSUInteger)hash {
    return _name.hash;
}
- (id)copyWithZone:(void *)zone {
    return self;
}
- (NSString *)description {
    return [NSString stringWithFormat:@"%@ {name = %@; object = %@; userInfo = %@}", [self class], _name, _object, _userInfo];
}
@end

// One observer. A center does not keep the objects it knows.
@interface IdunnObservation : NSObject {
    @package
    __weak id observer;
    SEL selector;
    void (^block)(NSNotification *notification);
    NSString *name;
    // Only compared, never used.
    const void *object;
    __weak NSOperationQueue *queue; // for the block
    BOOL has_queue, is_removed;
}
@end
@implementation IdunnObservation
@end

@implementation NSNotificationCenter {
    NSMutableArray *observations;
}
+ (NSNotificationCenter *)defaultCenter {
    static NSNotificationCenter *center;
    @synchronized(self) {
        if (!center) center = [NSNotificationCenter new];
        return center;
    }
}
- (instancetype)init {
    if ((self = [super init])) observations = [NSMutableArray array];
    return self;
}
- (void)add:(IdunnObservation *)observation name:(NSString *)name object:(id)object {
    observation->name = [name copy];
    observation->object = (__bridge const void *)object;
    @synchronized(self) {
        [observations addObject:observation];
    }
}
- (void)addObserver:(id)observer selector:(SEL)selector name:(NSString *)name object:(id)object {
    IdunnObservation *observation = [IdunnObservation new];
    observation->observer = observer;
    observation->selector = selector;
    [self add:observation name:name object:object];
}
// The result stands for the observer.
- (id)addObserverForName:(NSString *)name object:(id)object queue:(NSOperationQueue *)queue usingBlock:(void (^)(NSNotification *notification))block {
    IdunnObservation *observation = [IdunnObservation new];
    observation->queue = queue;
    observation->has_queue = queue != nil;
    observation->block = [block copy];
    [self add:observation name:name object:object];
    return observation;
}
- (void)removeObserver:(id)observer {
    [self removeObserver:observer name:nil object:nil];
}
- (void)removeObserver:(id)observer name:(NSString *)name object:(id)object {
    if (!observer) return;
    @synchronized(self) {
        for (NSUInteger i = observations.count; i-- > 0;) {
            IdunnObservation *observation = observations[i];
            id target = observation->block ? observation : observation->observer;
            // An observer that is gone is of no use either.
            BOOL matches = !target || (target == observer && (!name || [observation->name isEqualToString:name]) &&
                                       (!object || observation->object == (__bridge const void *)object));
            if (!matches) continue;
            observation->is_removed = YES;
            [observations removeObjectAtIndex:i];
        }
    }
}
- (void)postNotification:(NSNotification *)notification {
    NSMutableArray *matching = [NSMutableArray array];
    @synchronized(self) {
        for (IdunnObservation *observation in observations) {
            if (observation->name && ![observation->name isEqualToString:notification.name]) continue;
            if (observation->object && observation->object != (__bridge const void *)notification.object) continue;
            [matching addObject:observation];
        }
    }
    for (IdunnObservation *observation in matching) {
        // An observer before it can have removed it.
        if (observation->is_removed) continue;
        if (observation->block) {
            NSOperationQueue *queue = observation->queue;
            if (!observation->has_queue || (queue && queue == [NSOperationQueue currentQueue])) {
                observation->block(notification);
            } else if (queue) {
                // As in swift-corelibs-foundation, whoever posts waits for the block.
                void (^block)(NSNotification *) = observation->block;
                [queue addOperations:@[ [NSBlockOperation blockOperationWithBlock:^{ block(notification); }] ] waitUntilFinished:YES];
            }
            continue;
        }
        id observer = observation->observer;
        if (observer) ((void (*)(id, SEL, id))objc_msgSend)(observer, observation->selector, notification);
    }
}
- (void)postNotificationName:(NSString *)name object:(id)object {
    [self postNotificationName:name object:object userInfo:nil];
}
- (void)postNotificationName:(NSString *)name object:(id)object userInfo:(NSDictionary *)info {
    [self postNotification:[NSNotification notificationWithName:name object:object userInfo:info]];
}
@end
