// NSHashTable and NSPointerArray, whose members can be weak, compared by address, or no
// objects at all.
#include "Foundation.h"

enum { MEMORY = 0xff, STRONG = 0, ZEROING_WEAK = 1, OPAQUE = 2, WEAK = 5 };
enum { PERSONALITY = 0xff00, OBJECT = 0 << 8 };
enum { COPY_IN = 1 << 16 };

// One member. Its hash and address stay when a weak object is gone, so that it can be found.
@interface IdunnMember : NSObject {
    @public
    void *pointer;
    NSUInteger hash;
    BOOL is_object, is_weak; // it is compared as an object
    __weak id weak;
    id strong;
}
@end
@implementation IdunnMember
- (NSUInteger)hash { return hash; }
- (BOOL)isEqual:(IdunnMember *)other {
    if (self == other || pointer == other->pointer) return YES;
    if (!is_object) return NO;
    id left = is_weak ? weak : (__bridge id)pointer, right = other->is_weak ? other->weak : (__bridge id)other->pointer;
    return left && right && [left isEqual:right];
}
@end

// Without `keeps` the member is only for a search, which must work even for an object that is
// being deallocated.
static IdunnMember *make_member(void *pointer, NSUInteger options, BOOL keeps) {
    IdunnMember *member = [IdunnMember new];
    NSUInteger memory = options & MEMORY;
    member->is_object = (options & PERSONALITY) == OBJECT;
    member->pointer = pointer;
    if (!pointer) return member;
    if (keeps && options & COPY_IN) member->pointer = (__bridge void *)(member->strong = [(__bridge id)pointer copy]);
    else if (keeps && memory == STRONG) member->strong = (__bridge id)pointer;
    if (keeps && (memory == WEAK || memory == ZEROING_WEAK)) {
        member->is_weak = YES;
        member->weak = (__bridge id)member->pointer;
        member->strong = nil;
    }
    member->hash = member->is_object ? [(__bridge id)member->pointer hash] : (NSUInteger)pointer >> 4;
    return member;
}
// The pointer, or NULL if the object is gone.
static void *live(IdunnMember *member) {
    if (!member || !member->is_weak) return member ? member->pointer : NULL;
    __autoreleasing id object = member->weak; // the caller uses it after this
    return (__bridge void *)object;
}

@implementation NSHashTable {
    struct table table;
    NSUInteger options;
}
+ (NSHashTable *)hashTableWithOptions:(NSUInteger)options { return [[self alloc] initWithOptions:options capacity:0]; }
+ (NSHashTable *)weakObjectsHashTable { return [self hashTableWithOptions:WEAK]; }
+ (id)hashTableWithWeakObjects { return [self hashTableWithOptions:ZEROING_WEAK]; }
- (instancetype)initWithOptions:(NSUInteger)value capacity:(NSUInteger)capacity {
    if ((self = [super init])) options = value;
    return self;
}
- (void)dealloc { idunn_table_clear(&table); }
- (id)copyWithZone:(void *)zone {
    NSHashTable *copy = [NSHashTable hashTableWithOptions:options];
    [copy unionHashTable:self];
    return copy;
}

- (IdunnMember *)find:(void *)pointer { return pointer ? idunn_table_key(&table, make_member(pointer, options, NO)) : nil; }
- (void)forgetGone {
    if ((options & MEMORY) != WEAK && (options & MEMORY) != ZEROING_WEAK) return;
    NSUInteger position = 0;
    NSMutableArray *gone = nil;
    for (IdunnMember *member; (member = idunn_table_next(&table, &position, NULL));) {
        if (live(member)) continue;
        if (!gone) gone = [NSMutableArray array];
        [gone addObject:member];
    }
    for (IdunnMember *member in gone) idunn_table_remove(&table, member);
}
- (void)addObject:(__unsafe_unretained id)object {
    void *pointer = (__bridge void *)object;
    if (!pointer) return;
    IdunnMember *old = [self find:pointer];
    if (live(old)) return;
    if (old) idunn_table_remove(&table, old);
    if (4 * (table.count + 1) > 3 * table.capacity) [self forgetGone];
    idunn_table_set(&table, make_member(pointer, options, YES), nil, NO);
}
- (void)removeObject:(__unsafe_unretained id)object {
    IdunnMember *old = [self find:(__bridge void *)object];
    if (old) idunn_table_remove(&table, old);
}
- (void)removeAllObjects { idunn_table_clear(&table); }
- (id)member:(__unsafe_unretained id)object { return (__bridge id)live([self find:(__bridge void *)object]); }
- (BOOL)containsObject:(__unsafe_unretained id)object { return live([self find:(__bridge void *)object]) != NULL; }
- (NSUInteger)count {
    [self forgetGone];
    return table.count;
}
- (NSArray *)allObjects {
    NSMutableArray *objects = [NSMutableArray array];
    NSUInteger position = 0;
    for (IdunnMember *member; (member = idunn_table_next(&table, &position, NULL));) {
        void *pointer = live(member);
        if (pointer) [objects addObject:(__bridge id)pointer];
    }
    return [objects copy];
}
- (id)anyObject { return self.allObjects.firstObject; }
- (NSSet *)setRepresentation { return [NSSet setWithArray:self.allObjects]; }
- (NSEnumerator *)objectEnumerator { return self.allObjects.objectEnumerator; }
- (NSUInteger)countByEnumeratingWithState:(NSFastEnumerationState *)state objects:(__unsafe_unretained id *)buffer count:(NSUInteger)size {
    state->mutationsPtr = &table.changes;
    state->itemsPtr = buffer;
    NSUInteger count = 0;
    while (count < size) {
        IdunnMember *member = idunn_table_next(&table, &state->state, NULL);
        if (!member) break;
        void *pointer = live(member);
        if (pointer) buffer[count++] = (__bridge id)pointer;
    }
    return count;
}
- (BOOL)isSubsetOfHashTable:(NSHashTable *)other {
    for (id object in self) {
        if (![other containsObject:object]) return NO;
    }
    return YES;
}
- (BOOL)intersectsHashTable:(NSHashTable *)other {
    for (id object in self) {
        if ([other containsObject:object]) return YES;
    }
    return NO;
}
- (BOOL)isEqualToHashTable:(NSHashTable *)other { return self.count == other.count && [self isSubsetOfHashTable:other]; }
- (BOOL)isEqual:(id)other { return self == other || ([other isKindOfClass:[NSHashTable class]] && [self isEqualToHashTable:other]); }
- (NSUInteger)hash { return self.count; }
- (void)unionHashTable:(NSHashTable *)other {
    for (id object in other.allObjects) [self addObject:object];
}
- (void)minusHashTable:(NSHashTable *)other {
    for (id object in other.allObjects) [self removeObject:object];
}
- (void)intersectHashTable:(NSHashTable *)other {
    for (id object in self.allObjects) {
        if (![other containsObject:object]) [self removeObject:object];
    }
}
- (NSString *)description { return [NSString stringWithFormat:@"%@ %@", super.description, self.allObjects]; }
@end

@implementation NSPointerArray {
    NSMutableArray *members;
    NSUInteger options;
}
+ (NSPointerArray *)pointerArrayWithOptions:(NSUInteger)options { return [[self alloc] initWithOptions:options]; }
+ (NSPointerArray *)strongObjectsPointerArray { return [self pointerArrayWithOptions:STRONG]; }
+ (NSPointerArray *)weakObjectsPointerArray { return [self pointerArrayWithOptions:WEAK]; }
+ (id)pointerArrayWithStrongObjects { return [self strongObjectsPointerArray]; }
+ (id)pointerArrayWithWeakObjects { return [self weakObjectsPointerArray]; }
- (instancetype)initWithOptions:(NSUInteger)value {
    if (!(self = [super init])) return nil;
    // Members are found by their place, never by their value.
    options = (value & ~(NSUInteger)PERSONALITY) | 1 << 8;
    members = [NSMutableArray array];
    return self;
}
- (id)copyWithZone:(void *)zone {
    NSPointerArray *copy = [NSPointerArray pointerArrayWithOptions:options];
    for (NSUInteger i = 0; i < members.count; i++) [copy addPointer:live(members[i])];
    return copy;
}
- (NSUInteger)count { return members.count; }
- (void)setCount:(NSUInteger)count {
    while (members.count > count) [members removeLastObject];
    while (members.count < count) [self addPointer:NULL];
}
- (void *)pointerAtIndex:(NSUInteger)index { return live([members objectAtIndex:index]); }
- (void)addPointer:(void *)pointer { [members addObject:make_member(pointer, options, YES)]; }
- (void)insertPointer:(void *)pointer atIndex:(NSUInteger)index { [members insertObject:make_member(pointer, options, YES) atIndex:index]; }
- (void)replacePointerAtIndex:(NSUInteger)index withPointer:(void *)pointer {
    [members replaceObjectAtIndex:index withObject:make_member(pointer, options, YES)];
}
- (void)removePointerAtIndex:(NSUInteger)index { [members removeObjectAtIndex:index]; }
- (void)compact {
    [members removeObjectsAtIndexes:[members indexesOfObjectsPassingTest:^BOOL(id member, NSUInteger index, BOOL *stop) { return !live(member); }]];
}
- (NSArray *)allObjects {
    NSMutableArray *objects = [NSMutableArray array];
    for (IdunnMember *member in members) {
        void *pointer = live(member);
        if (pointer) [objects addObject:(__bridge id)pointer];
    }
    return [objects copy];
}
- (NSUInteger)countByEnumeratingWithState:(NSFastEnumerationState *)state objects:(__unsafe_unretained id *)buffer count:(NSUInteger)size {
    static unsigned long never;
    state->mutationsPtr = &never;
    state->itemsPtr = buffer;
    NSUInteger count = 0;
    for (; count < size && state->state < members.count; count++) buffer[count] = (__bridge id)live(members[state->state++]);
    return count;
}
@end
