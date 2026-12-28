// NSSortDescriptor, and sorting by them.
#include "Foundation.h"

void objc_msgSend(void);

@implementation NSSortDescriptor
+ (instancetype)sortDescriptorWithKey:(NSString *)key ascending:(BOOL)ascending {
    return [[self alloc] initWithKey:key ascending:ascending];
}
+ (instancetype)sortDescriptorWithKey:(NSString *)key ascending:(BOOL)ascending selector:(SEL)selector {
    return [[self alloc] initWithKey:key ascending:ascending selector:selector];
}
+ (instancetype)sortDescriptorWithKey:(NSString *)key ascending:(BOOL)ascending comparator:(NSComparator)comparator {
    return [[self alloc] initWithKey:key ascending:ascending comparator:comparator];
}
- (instancetype)initWithKey:(NSString *)key ascending:(BOOL)ascending {
    return [self initWithKey:key ascending:ascending selector:@selector(compare:)];
}
- (instancetype)initWithKey:(NSString *)key ascending:(BOOL)ascending selector:(SEL)selector {
    if (!(self = [super init])) return nil;
    _key = [key copy];
    _ascending = ascending;
    _selector = selector;
    return self;
}
- (instancetype)initWithKey:(NSString *)key ascending:(BOOL)ascending comparator:(NSComparator)comparator {
    if ((self = [self initWithKey:key ascending:ascending selector:NULL])) _comparator = [comparator copy];
    return self;
}
- (id)copyWithZone:(void *)zone { return self; }
- (id)reversedSortDescriptor {
    if (_comparator) return [[NSSortDescriptor alloc] initWithKey:_key ascending:!_ascending comparator:_comparator];
    return [[NSSortDescriptor alloc] initWithKey:_key ascending:!_ascending selector:_selector];
}
- (void)allowEvaluation {} // only one from an archive could not

- (NSComparisonResult)compareObject:(id)left toObject:(id)right {
    if (_key) {
        left = [left valueForKeyPath:_key];
        right = [right valueForKeyPath:_key];
    }
    NSComparisonResult order;
    if (_comparator) order = _comparator(left, right);
    // Nothing comes before something, because it cannot be asked.
    else if (!left || !right) order = (left != nil) - (right != nil);
    else order = ((NSComparisonResult(*)(id, SEL, id))objc_msgSend)(left, _selector, right);
    return _ascending ? order : -order;
}
- (BOOL)isEqual:(id)other {
    if (self == other) return YES;
    if (![other isKindOfClass:[NSSortDescriptor class]]) return NO;
    NSSortDescriptor *second = other;
    return _ascending == second->_ascending && _selector == second->_selector && _comparator == second->_comparator &&
           (_key == second->_key || [_key isEqual:second->_key]);
}
- (NSUInteger)hash { return _key.hash + _ascending; }
- (NSString *)description {
    return [NSString stringWithFormat:@"(%@, %s, %s)", _key, _ascending ? "ascending" : "descending", _selector ? sel_getName(_selector) : "block"];
}
@end

static NSComparator by_all(NSArray *descriptors) {
    return ^(id left, id right) {
        for (NSSortDescriptor *descriptor in descriptors) {
            NSComparisonResult order = [descriptor compareObject:left toObject:right];
            if (order) return order;
        }
        return (NSComparisonResult)NSOrderedSame;
    };
}

@implementation NSArray (Sorting)
- (NSArray *)sortedArrayUsingDescriptors:(NSArray *)descriptors { return [self sortedArrayUsingComparator:by_all(descriptors)]; }
- (NSArray *)sortedArrayUsingFunction:(NSInteger (*)(id, id, void *))function context:(void *)context {
    return [self sortedArrayUsingComparator:^(id left, id right) { return (NSComparisonResult)function(left, right, context); }];
}
// Sorting an array that is almost in order takes few steps here even without a hint.
- (NSData *)sortedArrayHint { return [NSData data]; }
- (NSArray *)sortedArrayUsingFunction:(NSInteger (*)(id, id, void *))function context:(void *)context hint:(NSData *)hint {
    return [self sortedArrayUsingFunction:function context:context];
}
@end
@implementation NSMutableArray (Sorting)
- (void)sortUsingDescriptors:(NSArray *)descriptors { [self sortUsingComparator:by_all(descriptors)]; }
- (void)sortUsingFunction:(NSInteger (*)(id, id, void *))function context:(void *)context {
    [self sortUsingComparator:^(id left, id right) { return (NSComparisonResult)function(left, right, context); }];
}
- (void)sortWithOptions:(NSUInteger)options usingComparator:(NSComparator)comparator { [self sortUsingComparator:comparator]; }
@end
@implementation NSSet (Sorting)
- (NSArray *)sortedArrayUsingDescriptors:(NSArray *)descriptors { return [self.allObjects sortedArrayUsingDescriptors:descriptors]; }
@end
@implementation NSDictionary (Sorting)
- (NSArray *)keysSortedByValueUsingComparator:(NSComparator)comparator {
    return [self.allKeys sortedArrayUsingComparator:^(id left, id right) { return comparator(self[left], self[right]); }];
}
- (NSArray *)keysSortedByValueWithOptions:(NSUInteger)options usingComparator:(NSComparator)comparator {
    return [self keysSortedByValueUsingComparator:comparator];
}
- (NSArray *)keysSortedByValueUsingSelector:(SEL)selector {
    return [self keysSortedByValueUsingComparator:^(id left, id right) {
        return ((NSComparisonResult(*)(id, SEL, id))objc_msgSend)(left, selector, right);
    }];
}
@end
