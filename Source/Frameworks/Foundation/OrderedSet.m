// NSOrderedSet and NSCountedSet.
#include "Foundation.h"

@interface NSOrderedSet () {
    @package
    NSMutableArray *list;
    NSMutableSet *members; // the same objects, to find them fast
}
@end

// What `array` and `set` return. They show later changes, as Apple's do.
@interface IdunnOrderedArray : NSArray {
    @public
    NSOrderedSet *source;
}
@end
@implementation IdunnOrderedArray
- (NSUInteger)count { return source->list.count; }
- (id)objectAtIndex:(NSUInteger)index { return [source->list objectAtIndex:index]; }
- (id)copyWithZone:(void *)zone { return [source->list copy]; }
@end
@interface IdunnOrderedMembers : NSSet {
    @public
    NSOrderedSet *source;
}
@end
@implementation IdunnOrderedMembers
- (NSUInteger)count { return source->list.count; }
- (id)member:(id)object { return [source->members member:object]; }
- (NSEnumerator *)objectEnumerator { return source->list.objectEnumerator; }
- (NSUInteger)countByEnumeratingWithState:(NSFastEnumerationState *)state objects:(__unsafe_unretained id *)buffer count:(NSUInteger)size {
    return [source->list countByEnumeratingWithState:state objects:buffer count:size];
}
- (id)copyWithZone:(void *)zone { return [source->members copy]; }
@end

@implementation NSOrderedSet
- (instancetype)initWithObjects:(const id[])objects count:(NSUInteger)count {
    if (!(self = [super init])) return nil;
    list = [NSMutableArray arrayWithCapacity:count];
    members = [NSMutableSet setWithCapacity:count];
    for (NSUInteger i = 0; i < count; i++) {
        if (!objects[i]) [NSException raise:NSInvalidArgumentException format:@"object %lu for an ordered set is nil", i];
        if ([members containsObject:objects[i]]) continue;
        [members addObject:objects[i]];
        [list addObject:objects[i]];
    }
    return self;
}
- (instancetype)init { return [self initWithObjects:NULL count:0]; }
- (instancetype)initWithArray:(NSArray *)array {
    if (!(self = [self init])) return nil;
    for (id object in array) {
        if ([members containsObject:object]) continue;
        [members addObject:object];
        [list addObject:object];
    }
    return self;
}
- (instancetype)initWithArray:(NSArray *)array copyItems:(BOOL)copies { return [self initWithArray:[[NSArray alloc] initWithArray:array copyItems:copies]]; }
- (instancetype)initWithArray:(NSArray *)array range:(NSRange)range copyItems:(BOOL)copies {
    return [self initWithArray:[array subarrayWithRange:range] copyItems:copies];
}
- (instancetype)initWithObject:(id)object { return [self initWithObjects:&object count:1]; }
- (instancetype)initWithObjects:(id)first, ... {
    NSMutableArray *objects = [NSMutableArray array];
    va_list arguments;
    va_start(arguments, first);
    for (id object = first; object; object = va_arg(arguments, id)) [objects addObject:object];
    va_end(arguments);
    return [self initWithArray:objects];
}
- (instancetype)initWithOrderedSet:(NSOrderedSet *)set { return [self initWithArray:set.array]; }
- (instancetype)initWithOrderedSet:(NSOrderedSet *)set copyItems:(BOOL)copies { return [self initWithArray:set.array copyItems:copies]; }
- (instancetype)initWithOrderedSet:(NSOrderedSet *)set range:(NSRange)range copyItems:(BOOL)copies {
    return [self initWithArray:set.array range:range copyItems:copies];
}
- (instancetype)initWithSet:(NSSet *)set { return [self initWithArray:set.allObjects]; }
- (instancetype)initWithSet:(NSSet *)set copyItems:(BOOL)copies { return [self initWithArray:set.allObjects copyItems:copies]; }
+ (instancetype)orderedSet { return [self new]; }
+ (instancetype)orderedSetWithObject:(id)object { return [[self alloc] initWithObject:object]; }
+ (instancetype)orderedSetWithObjects:(const id[])objects count:(NSUInteger)count { return [[self alloc] initWithObjects:objects count:count]; }
+ (instancetype)orderedSetWithObjects:(id)first, ... {
    NSMutableArray *objects = [NSMutableArray array];
    va_list arguments;
    va_start(arguments, first);
    for (id object = first; object; object = va_arg(arguments, id)) [objects addObject:object];
    va_end(arguments);
    return [[self alloc] initWithArray:objects];
}
+ (instancetype)orderedSetWithArray:(NSArray *)array { return [[self alloc] initWithArray:array]; }
+ (instancetype)orderedSetWithArray:(NSArray *)array range:(NSRange)range copyItems:(BOOL)copies {
    return [[self alloc] initWithArray:array range:range copyItems:copies];
}
+ (instancetype)orderedSetWithOrderedSet:(NSOrderedSet *)set { return [[self alloc] initWithOrderedSet:set]; }
+ (instancetype)orderedSetWithOrderedSet:(NSOrderedSet *)set range:(NSRange)range copyItems:(BOOL)copies {
    return [[self alloc] initWithOrderedSet:set range:range copyItems:copies];
}
+ (instancetype)orderedSetWithSet:(NSSet *)set { return [[self alloc] initWithSet:set]; }
+ (instancetype)orderedSetWithSet:(NSSet *)set copyItems:(BOOL)copies { return [[self alloc] initWithSet:set copyItems:copies]; }

- (id)copyWithZone:(void *)zone { return object_getClass(self) == [NSOrderedSet class] ? self : [[NSOrderedSet alloc] initWithOrderedSet:self]; }
- (id)mutableCopyWithZone:(void *)zone { return [[NSMutableOrderedSet alloc] initWithOrderedSet:self]; }
- (BOOL)isEqualToOrderedSet:(NSOrderedSet *)other { return other && [list isEqualToArray:other->list]; }
- (BOOL)isEqual:(id)other { return self == other || ([other isKindOfClass:[NSOrderedSet class]] && [self isEqualToOrderedSet:other]); }
- (NSUInteger)hash { return list.hash; }
- (NSString *)description { return list.description; }
- (NSString *)descriptionWithLocale:(id)locale { return list.description; }
- (NSString *)descriptionWithLocale:(id)locale indent:(NSUInteger)level { return [list descriptionWithLocale:locale indent:level]; }

- (NSUInteger)count { return list.count; }
- (id)objectAtIndex:(NSUInteger)index { return [list objectAtIndex:index]; }
- (id)objectAtIndexedSubscript:(NSUInteger)index { return [list objectAtIndex:index]; }
- (id)firstObject { return list.firstObject; }
- (id)lastObject { return list.lastObject; }
- (BOOL)containsObject:(id)object { return object && [members containsObject:object]; }
- (NSUInteger)indexOfObject:(id)object { return [self containsObject:object] ? [list indexOfObject:object] : NSNotFound; }
- (NSArray *)objectsAtIndexes:(NSIndexSet *)indexes { return [list objectsAtIndexes:indexes]; }
- (void)getObjects:(__unsafe_unretained id *)objects range:(NSRange)range { [list getObjects:objects range:range]; }
- (NSUInteger)countByEnumeratingWithState:(NSFastEnumerationState *)state objects:(__unsafe_unretained id *)buffer count:(NSUInteger)size {
    return [list countByEnumeratingWithState:state objects:buffer count:size];
}
- (NSEnumerator *)objectEnumerator { return list.objectEnumerator; }
- (NSEnumerator *)reverseObjectEnumerator { return list.reverseObjectEnumerator; }
- (NSOrderedSet *)reversedOrderedSet { return [NSOrderedSet orderedSetWithArray:list.reverseObjectEnumerator.allObjects]; }
- (NSArray *)array {
    IdunnOrderedArray *array = [IdunnOrderedArray new];
    array->source = self;
    return array;
}
- (NSSet *)set {
    IdunnOrderedMembers *set = [IdunnOrderedMembers new];
    set->source = self;
    return set;
}
- (id)valueForKey:(NSString *)key {
    id values = [list valueForKey:key];
    return [key hasPrefix:@"@"] ? values : [NSOrderedSet orderedSetWithArray:values];
}

- (BOOL)isSubsetOfSet:(NSSet *)other {
    for (id object in list) {
        if (![other containsObject:object]) return NO;
    }
    return YES;
}
- (BOOL)intersectsSet:(NSSet *)other {
    for (id object in list) {
        if ([other containsObject:object]) return YES;
    }
    return NO;
}
- (BOOL)isSubsetOfOrderedSet:(NSOrderedSet *)other { return [self isSubsetOfSet:other->members]; }
- (BOOL)intersectsOrderedSet:(NSOrderedSet *)other { return [self intersectsSet:other->members]; }

- (void)enumerateObjectsUsingBlock:(void (^)(id, NSUInteger, BOOL *))block { [list enumerateObjectsUsingBlock:block]; }
- (void)enumerateObjectsWithOptions:(NSUInteger)options usingBlock:(void (^)(id, NSUInteger, BOOL *))block {
    [list enumerateObjectsWithOptions:options usingBlock:block];
}
- (void)enumerateObjectsAtIndexes:(NSIndexSet *)indexes options:(NSUInteger)options usingBlock:(void (^)(id, NSUInteger, BOOL *))block {
    [list enumerateObjectsAtIndexes:indexes options:options usingBlock:block];
}
- (NSUInteger)indexOfObjectPassingTest:(BOOL (^)(id, NSUInteger, BOOL *))test { return [list indexOfObjectPassingTest:test]; }
- (NSUInteger)indexOfObjectWithOptions:(NSUInteger)options passingTest:(BOOL (^)(id, NSUInteger, BOOL *))test {
    return [list indexOfObjectWithOptions:options passingTest:test];
}
- (NSUInteger)indexOfObjectAtIndexes:(NSIndexSet *)indexes options:(NSUInteger)options passingTest:(BOOL (^)(id, NSUInteger, BOOL *))test {
    return [list indexOfObjectAtIndexes:indexes options:options passingTest:test];
}
- (NSIndexSet *)indexesOfObjectsPassingTest:(BOOL (^)(id, NSUInteger, BOOL *))test { return [list indexesOfObjectsPassingTest:test]; }
- (NSIndexSet *)indexesOfObjectsWithOptions:(NSUInteger)options passingTest:(BOOL (^)(id, NSUInteger, BOOL *))test {
    return [list indexesOfObjectsWithOptions:options passingTest:test];
}
- (NSIndexSet *)indexesOfObjectsAtIndexes:(NSIndexSet *)indexes options:(NSUInteger)options passingTest:(BOOL (^)(id, NSUInteger, BOOL *))test {
    return [list indexesOfObjectsAtIndexes:indexes options:options passingTest:test];
}
- (NSUInteger)indexOfObject:(id)object inSortedRange:(NSRange)range options:(NSUInteger)options usingComparator:(NSComparator)comparator {
    return [list indexOfObject:object inSortedRange:range options:options usingComparator:comparator];
}
- (NSArray *)sortedArrayUsingComparator:(NSComparator)comparator { return [list sortedArrayUsingComparator:comparator]; }
- (NSArray *)sortedArrayWithOptions:(NSUInteger)options usingComparator:(NSComparator)comparator { return [list sortedArrayUsingComparator:comparator]; }
- (NSArray *)sortedArrayUsingDescriptors:(NSArray *)descriptors { return [list sortedArrayUsingDescriptors:descriptors]; }
- (NSOrderedSet *)filteredOrderedSetUsingPredicate:(NSPredicate *)predicate {
    return [NSOrderedSet orderedSetWithArray:[list filteredArrayUsingPredicate:predicate]];
}
@end

@implementation NSMutableOrderedSet
- (instancetype)initWithCapacity:(NSUInteger)capacity { return [self init]; }
+ (instancetype)orderedSetWithCapacity:(NSUInteger)capacity { return [self new]; }

- (void)insertObject:(id)object atIndex:(NSUInteger)index {
    if ([members containsObject:object]) return;
    [list insertObject:object atIndex:index]; // throws for nil and a wrong index
    [members addObject:object];
}
- (void)removeObjectAtIndex:(NSUInteger)index {
    [members removeObject:[list objectAtIndex:index]];
    [list removeObjectAtIndex:index];
}
- (void)replaceObjectAtIndex:(NSUInteger)index withObject:(id)object {
    id old = [list objectAtIndex:index];
    if ([members containsObject:object] && ![old isEqual:object]) return;
    [list replaceObjectAtIndex:index withObject:object];
    [members removeObject:old];
    [members addObject:object];
}
- (void)setObject:(id)object atIndex:(NSUInteger)index {
    if (index == list.count) [self insertObject:object atIndex:index];
    else [self replaceObjectAtIndex:index withObject:object];
}
- (void)setObject:(id)object atIndexedSubscript:(NSUInteger)index { [self setObject:object atIndex:index]; }
- (void)addObject:(id)object { [self insertObject:object atIndex:list.count]; }
- (void)addObjects:(const id[])objects count:(NSUInteger)count {
    for (NSUInteger i = 0; i < count; i++) [self addObject:objects[i]];
}
- (void)addObjectsFromArray:(NSArray *)array {
    for (id object in [array copy]) [self addObject:object];
}
- (void)insertObjects:(NSArray *)objects atIndexes:(NSIndexSet *)indexes {
    if (objects.count != indexes.count) {
        [NSException raise:NSInvalidArgumentException format:@"%lu objects for %lu indexes", objects.count, indexes.count];
    }
    __block NSUInteger next = 0;
    [indexes enumerateIndexesUsingBlock:^(NSUInteger index, BOOL *stop) { [self insertObject:objects[next++] atIndex:index]; }];
}
- (void)exchangeObjectAtIndex:(NSUInteger)first withObjectAtIndex:(NSUInteger)second { [list exchangeObjectAtIndex:first withObjectAtIndex:second]; }
- (void)moveObjectsAtIndexes:(NSIndexSet *)indexes toIndex:(NSUInteger)index {
    NSArray *moved = [list objectsAtIndexes:indexes];
    [list removeObjectsAtIndexes:indexes];
    [list replaceObjectsInRange:NSMakeRange(index, 0) withObjectsFromArray:moved];
}
- (void)removeObject:(id)object {
    NSUInteger index = [self indexOfObject:object];
    if (index != NSNotFound) [self removeObjectAtIndex:index];
}
- (void)removeAllObjects {
    [list removeAllObjects];
    [members removeAllObjects];
}
- (void)removeObjectsAtIndexes:(NSIndexSet *)indexes {
    [members minusSet:[NSSet setWithArray:[list objectsAtIndexes:indexes]]];
    [list removeObjectsAtIndexes:indexes];
}
- (void)removeObjectsInRange:(NSRange)range { [self removeObjectsAtIndexes:[NSIndexSet indexSetWithIndexesInRange:range]]; }
- (void)removeObjectsInArray:(NSArray *)array { [self minusSet:[NSSet setWithArray:array]]; }
- (void)replaceObjectsAtIndexes:(NSIndexSet *)indexes withObjects:(NSArray *)objects {
    if (objects.count != indexes.count) {
        [NSException raise:NSInvalidArgumentException format:@"%lu objects for %lu indexes", objects.count, indexes.count];
    }
    __block NSUInteger next = 0;
    [indexes enumerateIndexesUsingBlock:^(NSUInteger index, BOOL *stop) { [self replaceObjectAtIndex:index withObject:objects[next++]]; }];
}
- (void)replaceObjectsInRange:(NSRange)range withObjects:(const id[])objects count:(NSUInteger)count {
    NSArray *added = [NSArray arrayWithObjects:objects count:count];
    [self removeObjectsInRange:range];
    NSUInteger index = range.location;
    for (id object in added) {
        if (![members containsObject:object]) [self insertObject:object atIndex:index++];
    }
}
- (void)unionSet:(NSSet *)other { [self addObjectsFromArray:other.allObjects]; }
- (void)unionOrderedSet:(NSOrderedSet *)other { [self addObjectsFromArray:other->list]; }
- (void)minusSet:(NSSet *)other {
    [self removeObjectsAtIndexes:[list indexesOfObjectsPassingTest:^BOOL(id object, NSUInteger index, BOOL *stop) { return [other containsObject:object]; }]];
}
- (void)minusOrderedSet:(NSOrderedSet *)other { [self minusSet:other->members]; }
- (void)intersectSet:(NSSet *)other {
    [self removeObjectsAtIndexes:[list indexesOfObjectsPassingTest:^BOOL(id object, NSUInteger index, BOOL *stop) { return ![other containsObject:object]; }]];
}
- (void)intersectOrderedSet:(NSOrderedSet *)other { [self intersectSet:other->members]; }
- (void)filterUsingPredicate:(NSPredicate *)predicate { [self intersectSet:[NSSet setWithArray:[list filteredArrayUsingPredicate:predicate]]]; }
- (void)sortUsingComparator:(NSComparator)comparator { [list sortUsingComparator:comparator]; }
- (void)sortWithOptions:(NSUInteger)options usingComparator:(NSComparator)comparator { [list sortUsingComparator:comparator]; }
- (void)sortUsingDescriptors:(NSArray *)descriptors { [list sortUsingDescriptors:descriptors]; }
- (void)sortRange:(NSRange)range options:(NSUInteger)options usingComparator:(NSComparator)comparator {
    [list replaceObjectsInRange:range withObjectsFromArray:[[list subarrayWithRange:range] sortedArrayUsingComparator:comparator]];
}
@end

// ---- NSCountedSet ----

@implementation NSCountedSet {
    NSMutableDictionary *counts; // the objects are not copied, so they are kept by address
}
- (NSUInteger)countForObject:(id)object {
    id member = object ? [self member:object] : nil;
    return member ? [counts[[NSValue valueWithPointer:(__bridge void *)member]] unsignedIntegerValue] : 0;
}
- (void)addObject:(id)object {
    if (!counts) counts = [NSMutableDictionary dictionary];
    id member = [self member:object];
    if (!member) [super addObject:member = object];
    NSValue *key = [NSValue valueWithPointer:(__bridge void *)member];
    counts[key] = @([counts[key] unsignedIntegerValue] + 1);
}
- (void)removeObject:(id)object {
    NSUInteger count = [self countForObject:object];
    if (!count) return;
    NSValue *key = [NSValue valueWithPointer:(__bridge void *)[self member:object]];
    if (count > 1) {
        counts[key] = @(count - 1);
    } else {
        [counts removeObjectForKey:key];
        [super removeObject:object];
    }
}
- (void)removeAllObjects {
    [counts removeAllObjects];
    [super removeAllObjects];
}
- (instancetype)initWithArray:(NSArray *)array {
    if ((self = [self init])) [self addObjectsFromArray:array];
    return self;
}
- (instancetype)initWithSet:(NSSet *)set {
    if (!(self = [self init])) return nil;
    BOOL has_counts = [set isKindOfClass:[NSCountedSet class]];
    for (id object in set) {
        for (NSUInteger left = has_counts ? [(NSCountedSet *)set countForObject:object] : 1; left; left--) [self addObject:object];
    }
    return self;
}
- (instancetype)initWithObjects:(const id[])objects count:(NSUInteger)count { return [self initWithArray:[NSArray arrayWithObjects:objects count:count]]; }
- (id)copyWithZone:(void *)zone { return [[NSCountedSet alloc] initWithSet:self]; }
- (id)mutableCopyWithZone:(void *)zone { return [[NSCountedSet alloc] initWithSet:self]; }
@end
