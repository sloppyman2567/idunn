// NSSet and NSMutableSet.
#include "Foundation.h"

@implementation NSSet
- (instancetype)initWithObjects:(const id[])objects count:(NSUInteger)count {
    if (!(self = [super init])) return nil;
    for (NSUInteger i = 0; i < count; i++) {
        if (!objects[i]) [NSException raise:NSInvalidArgumentException format:@"object %lu for a set is nil", i];
        idunn_table_set(&table, objects[i], nil, NO);
    }
    return self;
}
- (void)dealloc {
    idunn_table_clear(&table);
}
- (NSUInteger)count {
    return table.count;
}
- (id)member:(id)object {
    return idunn_table_key(&table, object);
}
- (NSEnumerator *)objectEnumerator {
    return [self.allObjects objectEnumerator];
}
- (NSUInteger)countByEnumeratingWithState:(NSFastEnumerationState *)state
                                  objects:(__unsafe_unretained id *)buffer
                                    count:(NSUInteger)size {
    return idunn_table_enumerate(&table, state, buffer, size);
}
- (id)copyWithZone:(void *)zone {
    if ([self class] == [NSSet class]) return self;
    return [[NSSet alloc] initWithSet:self];
}
- (id)mutableCopyWithZone:(void *)zone {
    return [[NSMutableSet alloc] initWithSet:self];
}
- (BOOL)isEqual:(id)object {
    return object == self || ([object isKindOfClass:[NSSet class]] && [self isEqualToSet:object]);
}
- (NSUInteger)hash {
    return self.count;
}
- (NSString *)description {
    return [NSString stringWithFormat:@"{%@}", self.allObjects];
}
// Without the objects that have no value, unlike an array.
- (id)valueForKey:(NSString *)key {
    if ([key hasPrefix:@"@"]) return [super valueForKey:[key substringFromIndex:1]];
    NSMutableSet *values = [NSMutableSet set];
    for (id object in self) {
        id value = [object valueForKey:key];
        if (value) [values addObject:value];
    }
    return values;
}
@end

@implementation NSSet (Using)
+ (instancetype)set {
    return [[self alloc] init];
}
+ (instancetype)setWithObject:(id)object {
    return [[self alloc] initWithObjects:&object count:1];
}
+ (instancetype)setWithObjects:(id)first, ... {
    NSMutableArray *objects = [NSMutableArray array];
    va_list more;
    va_start(more, first);
    for (id object = first; object; object = va_arg(more, id)) [objects addObject:object];
    va_end(more);
    return [[self alloc] initWithArray:objects];
}
+ (instancetype)setWithArray:(NSArray *)array {
    return [[self alloc] initWithArray:array];
}
+ (instancetype)setWithSet:(NSSet *)set {
    return [[self alloc] initWithSet:set];
}
- (instancetype)initWithArray:(NSArray *)array {
    if (!(self = [self init])) return nil;
    for (id object in array) idunn_table_set(&table, object, nil, NO);
    return self;
}
- (instancetype)initWithSet:(NSSet *)set {
    if (!(self = [self init])) return nil;
    for (id object in set) idunn_table_set(&table, object, nil, NO);
    return self;
}
- (NSArray *)allObjects {
    NSMutableArray *objects = [NSMutableArray array];
    for (id object in self) [objects addObject:object];
    return objects;
}
- (id)anyObject {
    for (id object in self) return object;
    return nil;
}
- (BOOL)containsObject:(id)object {
    return [self member:object] != nil;
}
- (BOOL)isSubsetOfSet:(NSSet *)other {
    if (self.count > other.count) return NO;
    for (id object in self) {
        if (![other containsObject:object]) return NO;
    }
    return YES;
}
- (BOOL)isEqualToSet:(NSSet *)other {
    return other && self.count == other.count && [self isSubsetOfSet:other];
}
- (BOOL)intersectsSet:(NSSet *)other {
    for (id object in self) {
        if ([other containsObject:object]) return YES;
    }
    return NO;
}
@end

@implementation NSMutableSet
- (void)addObject:(id)object {
    if (!object) [NSException raise:NSInvalidArgumentException format:@"an object for a set is nil"];
    idunn_table_set(&table, object, nil, NO);
}
- (void)removeObject:(id)object {
    idunn_table_remove(&table, object);
}
@end

@implementation NSMutableSet (Changing)
+ (instancetype)setWithCapacity:(NSUInteger)capacity {
    return [[self alloc] init];
}
- (instancetype)initWithCapacity:(NSUInteger)capacity {
    return [self init];
}
- (void)addObjectsFromArray:(NSArray *)array {
    for (id object in array) [self addObject:object];
}
- (void)unionSet:(NSSet *)other {
    if (other == self) return;
    for (id object in other) [self addObject:object];
}
- (void)minusSet:(NSSet *)other {
    for (id object in other == self ? [other copy] : other) [self removeObject:object];
}
- (void)intersectSet:(NSSet *)other {
    for (id object in self.allObjects) {
        if (![other containsObject:object]) [self removeObject:object];
    }
}
- (void)removeAllObjects {
    idunn_table_clear(&table);
}
@end
