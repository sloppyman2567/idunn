// NSArray, NSMutableArray and NSEnumerator.
#include "Foundation.h"

// What [NSArray alloc] and [NSMutableArray alloc] give. A program's own
// subclasses have no storage here and answer `count` and `objectAtIndex:`.
struct items {
    __strong id *objects;
    NSUInteger count, room;
    unsigned long changes;
};
@interface IdunnArray : NSArray {
    struct items items;
}
@end
@interface IdunnMutableArray : NSMutableArray {
    struct items items;
}
@end

static void fill(struct items *items, const id *objects, NSUInteger count) {
    items->objects = (__strong id *)idunn_allocate(count * sizeof(id));
    items->count = items->room = count;
    for (NSUInteger i = 0; i < count; i++) {
        if (!objects[i]) {
            [NSException raise:NSInvalidArgumentException format:@"object %lu for an array is nil", i];
        }
        items->objects[i] = objects[i];
    }
}
static void empty(struct items *items) {
    struct items old = *items;
    *items = (struct items){.changes = old.changes + 1};
    for (NSUInteger i = 0; i < old.count; i++) old.objects[i] = nil;
    free((void *)old.objects);
}

// ---- NSEnumerator ----

@implementation NSEnumerator
- (id)nextObject {
    return nil;
}
- (NSArray *)allObjects {
    NSMutableArray *objects = [NSMutableArray array];
    for (id object; (object = [self nextObject]);) [objects addObject:object];
    return objects;
}
- (NSUInteger)countByEnumeratingWithState:(NSFastEnumerationState *)state
                                  objects:(__unsafe_unretained id *)buffer
                                    count:(NSUInteger)size {
    __autoreleasing id object = [self nextObject]; // the loop uses it after this
    static unsigned long never;
    state->state = 1;
    state->itemsPtr = buffer;
    state->mutationsPtr = &never;
    if (!object) return 0;
    buffer[0] = object;
    return 1;
}
@end

@interface IdunnArrayEnumerator : NSEnumerator {
    @package
    NSArray *array;
    NSUInteger next;
}
@end
@implementation IdunnArrayEnumerator
- (id)nextObject {
    return next < array.count ? [array objectAtIndex:next++] : nil;
}
@end
@interface IdunnReverseEnumerator : NSEnumerator {
    @package
    NSArray *array;
    NSUInteger left;
}
@end
@implementation IdunnReverseEnumerator
- (id)nextObject {
    return left ? [array objectAtIndex:--left] : nil;
}
@end

// ---- NSArray ----

@implementation NSArray
+ (instancetype)allocWithZone:(void *)zone {
    if (self == [NSArray class]) return (id)[IdunnArray allocWithZone:zone];
    return [super allocWithZone:zone];
}
+ (instancetype)alloc {
    return [self allocWithZone:NULL];
}
- (instancetype)initWithObjects:(const id[])objects count:(NSUInteger)count {
    return [self init];
}
- (NSUInteger)count {
    [self doesNotRecognizeSelector:_cmd];
    return 0;
}
- (id)objectAtIndex:(NSUInteger)index {
    [self doesNotRecognizeSelector:_cmd];
    return nil;
}
- (NSUInteger)countByEnumeratingWithState:(NSFastEnumerationState *)state
                                  objects:(__unsafe_unretained id *)buffer
                                    count:(NSUInteger)size {
    NSUInteger count = 0, all = self.count;
    static unsigned long never;
    state->itemsPtr = buffer;
    state->mutationsPtr = &never;
    while (count < size && state->state < all) buffer[count++] = [self objectAtIndex:state->state++];
    return count;
}
- (id)copyWithZone:(void *)zone {
    return [[NSArray alloc] initWithArray:self];
}
- (id)mutableCopyWithZone:(void *)zone {
    return [[NSMutableArray alloc] initWithArray:self];
}
- (BOOL)isEqual:(id)object {
    return object == self || ([object isKindOfClass:[NSArray class]] && [self isEqualToArray:object]);
}
- (NSUInteger)hash {
    return self.count;
}
- (NSString *)description {
    NSMutableString *text = [NSMutableString stringWithString:@"("];
    NSUInteger left = self.count;
    for (id object in self) {
        NSString *item = [[object description] stringByReplacingOccurrencesOfString:@"\n" withString:@"\n    "];
        [text appendFormat:@"\n    %@%@", item, --left ? @"," : @""];
    }
    [text appendString:@"\n)"];
    return text;
}
// A key is asked of every object, as in "values.name".
- (id)valueForKey:(NSString *)key {
    if ([key hasPrefix:@"@"]) return [super valueForKey:[key substringFromIndex:1]];
    NSMutableArray *values = [NSMutableArray array];
    for (id object in self) {
        id value = [object valueForKey:key];
        [values addObject:value ? value : [NSNull null]];
    }
    return values;
}
@end

@implementation NSArray (Using)
+ (instancetype)array {
    return [[self alloc] init];
}
+ (instancetype)arrayWithObject:(id)object {
    return [[self alloc] initWithObjects:&object count:1];
}
+ (instancetype)arrayWithObjects:(const id[])objects count:(NSUInteger)count {
    return [[self alloc] initWithObjects:objects count:count];
}
+ (instancetype)arrayWithArray:(NSArray *)array {
    return [[self alloc] initWithArray:array];
}
static NSArray *collect(id first, va_list more) {
    NSMutableArray *array = [NSMutableArray array];
    for (id object = first; object; object = va_arg(more, id)) [array addObject:object];
    return array;
}
+ (instancetype)arrayWithObjects:(id)first, ... {
    va_list more;
    va_start(more, first);
    NSArray *array = collect(first, more);
    va_end(more);
    return [[self alloc] initWithArray:array];
}
- (instancetype)initWithObjects:(id)first, ... {
    va_list more;
    va_start(more, first);
    NSArray *array = collect(first, more);
    va_end(more);
    return [self initWithArray:array];
}
- (instancetype)initWithArray:(NSArray *)array {
    NSUInteger count = array.count;
    __strong id *objects = (__strong id *)idunn_allocate(count * sizeof(id));
    for (NSUInteger i = 0; i < count; i++) objects[i] = [array objectAtIndex:i];
    self = [self initWithObjects:objects count:count];
    for (NSUInteger i = 0; i < count; i++) objects[i] = nil;
    free((void *)objects);
    return self;
}
- (id)objectAtIndexedSubscript:(NSUInteger)index {
    return [self objectAtIndex:index];
}
- (id)firstObject {
    return self.count ? [self objectAtIndex:0] : nil;
}
- (id)lastObject {
    return self.count ? [self objectAtIndex:self.count - 1] : nil;
}
- (NSUInteger)indexOfObject:(id)object {
    for (NSUInteger i = 0; i < self.count; i++) {
        id own = [self objectAtIndex:i];
        if (own == object || [own isEqual:object]) return i;
    }
    return NSNotFound;
}
- (NSUInteger)indexOfObjectIdenticalTo:(id)object {
    for (NSUInteger i = 0; i < self.count; i++) {
        if ([self objectAtIndex:i] == object) return i;
    }
    return NSNotFound;
}
- (BOOL)containsObject:(id)object {
    return [self indexOfObject:object] != NSNotFound;
}
- (BOOL)isEqualToArray:(NSArray *)other {
    NSUInteger count = self.count;
    if (!other || other.count != count) return NO;
    for (NSUInteger i = 0; i < count; i++) {
        if (![[self objectAtIndex:i] isEqual:[other objectAtIndex:i]]) return NO;
    }
    return YES;
}
- (NSArray *)arrayByAddingObject:(id)object {
    NSMutableArray *array = [self mutableCopy];
    [array addObject:object];
    return [array copy];
}
- (NSArray *)arrayByAddingObjectsFromArray:(NSArray *)array {
    NSMutableArray *result = [self mutableCopy];
    [result addObjectsFromArray:array];
    return [result copy];
}
- (NSArray *)subarrayWithRange:(NSRange)range {
    NSUInteger count = self.count;
    if (range.location > count || range.length > count - range.location) {
        idunn_out_of_range(self, _cmd, range.location + range.length, count);
    }
    NSMutableArray *array = [NSMutableArray array];
    for (NSUInteger i = 0; i < range.length; i++) [array addObject:[self objectAtIndex:range.location + i]];
    return [array copy];
}
- (NSString *)componentsJoinedByString:(NSString *)separator {
    NSMutableString *text = [NSMutableString string];
    BOOL is_first = YES;
    for (id object in self) {
        if (!is_first && separator) [text appendString:separator];
        [text appendString:[object description]];
        is_first = NO;
    }
    return [text copy];
}
- (NSArray *)sortedArrayUsingSelector:(SEL)selector {
    NSMutableArray *array = [self mutableCopy];
    [array sortUsingSelector:selector];
    return [array copy];
}
- (NSArray *)sortedArrayUsingComparator:(NSComparator)comparator {
    NSMutableArray *array = [self mutableCopy];
    [array sortUsingComparator:comparator];
    return [array copy];
}
// Every sort here keeps the order of equal objects, whatever the options say.
- (NSArray *)sortedArrayWithOptions:(NSUInteger)options usingComparator:(NSComparator)comparator {
    return [self sortedArrayUsingComparator:comparator];
}
- (void)enumerateObjectsUsingBlock:(void (^)(id, NSUInteger, BOOL *))block {
    BOOL stop = NO;
    NSUInteger index = 0;
    for (id object in self) {
        block(object, index++, &stop);
        if (stop) break;
    }
}
- (NSEnumerator *)objectEnumerator {
    IdunnArrayEnumerator *enumerator = [IdunnArrayEnumerator new];
    enumerator->array = self;
    return enumerator;
}
- (NSEnumerator *)reverseObjectEnumerator {
    IdunnReverseEnumerator *enumerator = [IdunnReverseEnumerator new];
    enumerator->array = self;
    enumerator->left = self.count;
    return enumerator;
}
@end

@implementation IdunnArray
- (instancetype)initWithObjects:(const id[])objects count:(NSUInteger)count {
    if ((self = [super init])) fill(&items, objects, count);
    return self;
}
- (void)dealloc {
    empty(&items);
}
- (NSUInteger)count {
    return items.count;
}
- (id)objectAtIndex:(NSUInteger)index {
    if (index >= items.count) idunn_out_of_range(self, _cmd, index, items.count);
    return items.objects[index];
}
- (id)copyWithZone:(void *)zone {
    return self;
}
@end

// `@[]` is this one object.
@interface IdunnEmptyArray : IdunnArray
@end
@implementation IdunnEmptyArray
+ (void)load {
    idunn_never_free(self);
}
@end
CONSTANT_OBJECT(__NSArray0__struct, IdunnEmptyArray, struct items, {0});
// Older compilers load it from here (clang CGObjC.cpp).
EXPORT const void *const __NSArray0__ = &__NSArray0__struct;

// Newer compilers write an array of constants as an object with this layout.
EXPORT @interface NSConstantArray : NSArray {
    NSUInteger count;
    const void *const *objects;
}
@end
@implementation NSConstantArray
+ (void)load {
    idunn_never_free(self);
}
- (NSUInteger)count {
    return count;
}
- (id)objectAtIndex:(NSUInteger)index {
    if (index >= count) idunn_out_of_range(self, _cmd, index, count);
    return (__bridge id)objects[index];
}
- (id)copyWithZone:(void *)zone {
    return self;
}
@end

@implementation NSMutableArray
+ (instancetype)allocWithZone:(void *)zone {
    if (self == [NSMutableArray class]) return (id)[IdunnMutableArray allocWithZone:zone];
    return [super allocWithZone:zone];
}
- (void)insertObject:(id)object atIndex:(NSUInteger)index {
    [self doesNotRecognizeSelector:_cmd];
}
- (void)removeObjectAtIndex:(NSUInteger)index {
    [self doesNotRecognizeSelector:_cmd];
}
- (void)replaceObjectAtIndex:(NSUInteger)index withObject:(id)object {
    [self doesNotRecognizeSelector:_cmd];
}
@end

@implementation NSMutableArray (Changing)
+ (instancetype)arrayWithCapacity:(NSUInteger)capacity {
    return [[self alloc] initWithCapacity:capacity];
}
- (instancetype)initWithCapacity:(NSUInteger)capacity {
    return [self init];
}
- (void)addObject:(id)object {
    [self insertObject:object atIndex:self.count];
}
- (void)addObjectsFromArray:(NSArray *)array {
    for (id object in array == self ? [array copy] : array) [self addObject:object];
}
- (void)setObject:(id)object atIndexedSubscript:(NSUInteger)index {
    if (index == self.count) {
        [self addObject:object];
    } else {
        [self replaceObjectAtIndex:index withObject:object];
    }
}
- (void)removeObject:(id)object {
    for (NSUInteger i = self.count; i-- > 0;) {
        if ([[self objectAtIndex:i] isEqual:object]) [self removeObjectAtIndex:i];
    }
}
- (void)removeObjectIdenticalTo:(id)object {
    for (NSUInteger i = self.count; i-- > 0;) {
        if ([self objectAtIndex:i] == object) [self removeObjectAtIndex:i];
    }
}
- (void)removeLastObject {
    if (self.count) [self removeObjectAtIndex:self.count - 1];
}
- (void)removeAllObjects {
    while (self.count) [self removeLastObject];
}

// A merge sort: equal objects keep their order.
static void sort(__unsafe_unretained id *objects, __unsafe_unretained id *room, NSUInteger count,
                 NSComparator compare) {
    if (count < 2) return;
    NSUInteger half = count / 2, left = 0, right = half, out = 0;
    sort(objects, room, half, compare);
    sort(objects + half, room, count - half, compare);
    while (left < half && right < count) {
        // Some functions return a difference instead of an NSComparisonResult.
        BOOL take_left = compare(objects[left], objects[right]) <= NSOrderedSame;
        room[out++] = objects[take_left ? left++ : right++];
    }
    while (left < half) room[out++] = objects[left++];
    memcpy((void *)objects, (void *)room, out * sizeof(id));
}
- (void)sortUsingComparator:(NSComparator)comparator {
    NSArray *old = [self copy]; // keeps them alive
    NSUInteger count = old.count, i = 0;
    __unsafe_unretained id *objects = (__unsafe_unretained id *)idunn_allocate(2 * count * sizeof(id));
    for (id object in old) objects[i++] = object;
    @try {
        sort(objects, objects + count, count, comparator);
        for (i = 0; i < count; i++) [self replaceObjectAtIndex:i withObject:objects[i]];
    } @finally {
        free((void *)objects);
    }
}
- (void)sortUsingSelector:(SEL)selector {
    [self sortUsingComparator:^(id left, id right) {
        return ((NSComparisonResult(*)(id, SEL, id))objc_msgSend)(left, selector, right);
    }];
}
@end

@implementation IdunnMutableArray
- (instancetype)initWithObjects:(const id[])objects count:(NSUInteger)count {
    if ((self = [super init])) fill(&items, objects, count);
    return self;
}
- (void)dealloc {
    empty(&items);
}
- (NSUInteger)count {
    return items.count;
}
- (id)objectAtIndex:(NSUInteger)index {
    if (index >= items.count) idunn_out_of_range(self, _cmd, index, items.count);
    return items.objects[index];
}
- (NSUInteger)countByEnumeratingWithState:(NSFastEnumerationState *)state
                                  objects:(__unsafe_unretained id *)buffer
                                    count:(NSUInteger)size {
    NSUInteger count = [super countByEnumeratingWithState:state objects:buffer count:size];
    state->mutationsPtr = &items.changes;
    return count;
}
- (void)insertObject:(id)object atIndex:(NSUInteger)index {
    if (!object) [NSException raise:NSInvalidArgumentException format:@"an object for an array is nil"];
    if (index > items.count) idunn_out_of_range(self, _cmd, index, items.count);
    if (items.count == items.room) {
        items.room = 2 * items.room + 4;
        items.objects = (__strong id *)idunn_grow((void *)items.objects, items.room * sizeof(id));
    }
    void **place = (void **)(void *)items.objects + index; // moved without counting
    memmove(place + 1, place, (items.count - index) * sizeof *place);
    *place = NULL;
    items.objects[index] = object;
    items.count++;
    items.changes++;
}
- (void)removeObjectAtIndex:(NSUInteger)index {
    if (index >= items.count) idunn_out_of_range(self, _cmd, index, items.count);
    id old = items.objects[index]; // released last
    items.objects[index] = nil;
    void **place = (void **)(void *)items.objects + index;
    memmove(place, place + 1, (items.count - index - 1) * sizeof *place);
    items.count--;
    items.changes++;
    (void)old;
}
- (void)replaceObjectAtIndex:(NSUInteger)index withObject:(id)object {
    if (!object) [NSException raise:NSInvalidArgumentException format:@"an object for an array is nil"];
    if (index >= items.count) idunn_out_of_range(self, _cmd, index, items.count);
    items.objects[index] = object;
}
- (void)removeAllObjects {
    empty(&items);
}
@end
