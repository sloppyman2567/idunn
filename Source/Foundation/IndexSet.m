// NSIndexSet and NSIndexPath.
#include "Foundation.h"

enum { REVERSE = 2 }; // NSEnumerationReverse; what may run at once runs in order here

@interface NSIndexSet () {
    @package
    NSRange *ranges; // in order, and neither empty nor touching
    NSUInteger used, room;
}
@end

static void check_range(NSRange range) {
    if (range.location > NSNotFound || range.length > NSNotFound - range.location) {
        [NSException raise:NSRangeException format:@"Range {%lu, %lu} exceeds maximum index value of NSNotFound - 1", range.location, range.length];
    }
}
// The first range that ends after an index.
static NSUInteger find_range(const NSIndexSet *set, NSUInteger index) {
    NSUInteger low = 0, high = set->used;
    while (low < high) {
        NSUInteger middle = (low + high) / 2;
        if (NSMaxRange(set->ranges[middle]) > index) high = middle;
        else low = middle + 1;
    }
    return low;
}
// Put `count` ranges in the place of those from `from` to `to`.
static void replace_ranges(NSIndexSet *set, NSUInteger from, NSUInteger to, const NSRange *ranges, NSUInteger count) {
    NSUInteger used = set->used - (to - from) + count;
    if (used > set->room) {
        set->room = 2 * used;
        set->ranges = idunn_grow(set->ranges, set->room * sizeof *set->ranges);
    }
    memmove(set->ranges + from + count, set->ranges + to, (set->used - to) * sizeof *set->ranges);
    memcpy(set->ranges + from, ranges, count * sizeof *ranges);
    set->used = used;
}
static void add_range(NSIndexSet *set, NSRange range) {
    check_range(range);
    if (!range.length) return;
    // Ranges that only touch become one.
    NSUInteger from = range.location ? find_range(set, range.location - 1) : 0, to = from, end = NSMaxRange(range);
    for (; to < set->used && set->ranges[to].location <= end; to++) {
        range.location = MIN(range.location, set->ranges[to].location);
        end = MAX(end, NSMaxRange(set->ranges[to]));
    }
    range.length = end - range.location;
    replace_ranges(set, from, to, &range, 1);
}
static void remove_range(NSIndexSet *set, NSRange range) {
    check_range(range);
    if (!range.length) return;
    NSUInteger from = find_range(set, range.location), to = from, end = NSMaxRange(range), kept = 0;
    NSRange rest[2];
    for (; to < set->used && set->ranges[to].location < end; to++) {
        NSRange old = set->ranges[to];
        if (old.location < range.location) rest[kept++] = NSMakeRange(old.location, range.location - old.location);
        if (NSMaxRange(old) > end) rest[kept++] = NSMakeRange(end, NSMaxRange(old) - end);
    }
    replace_ranges(set, from, to, rest, kept);
}

@implementation NSIndexSet
+ (instancetype)indexSet { return [self new]; }
+ (instancetype)indexSetWithIndex:(NSUInteger)index { return [[self alloc] initWithIndex:index]; }
+ (instancetype)indexSetWithIndexesInRange:(NSRange)range { return [[self alloc] initWithIndexesInRange:range]; }
- (instancetype)initWithIndex:(NSUInteger)index { return [self initWithIndexesInRange:NSMakeRange(index, 1)]; }
- (instancetype)initWithIndexesInRange:(NSRange)range {
    if ((self = [super init])) add_range(self, range);
    return self;
}
- (instancetype)initWithIndexSet:(NSIndexSet *)other {
    if ((self = [super init])) replace_ranges(self, 0, 0, other->ranges, other->used);
    return self;
}
- (void)dealloc { free(ranges); }
- (id)copyWithZone:(void *)zone {
    return object_getClass(self) == [NSIndexSet class] ? self : [[NSIndexSet alloc] initWithIndexSet:self];
}
- (id)mutableCopyWithZone:(void *)zone { return [[NSMutableIndexSet alloc] initWithIndexSet:self]; }
- (BOOL)isEqualToIndexSet:(NSIndexSet *)other {
    return self == other || (other && used == other->used && !memcmp(ranges, other->ranges, used * sizeof *ranges));
}
- (BOOL)isEqual:(id)other { return [other isKindOfClass:[NSIndexSet class]] && [self isEqualToIndexSet:other]; }
- (NSUInteger)hash { return used ? ranges[0].location + 31 * self.lastIndex + 961 * used : 0; }
- (NSString *)description {
    NSMutableString *text = [NSMutableString stringWithFormat:@"%@[number of indexes: %lu (in %lu ranges), indexes: (", super.description, self.count, used];
    for (NSUInteger i = 0; i < used; i++) {
        [text appendFormat:ranges[i].length > 1 ? @"%s%lu-%lu" : @"%s%lu", i ? " " : "", ranges[i].location, NSMaxRange(ranges[i]) - 1];
    }
    return [text stringByAppendingString:@")]"];
}

// ---- Asking ----

- (NSUInteger)count { return [self countOfIndexesInRange:NSMakeRange(0, NSNotFound)]; }
- (NSUInteger)countOfIndexesInRange:(NSRange)range {
    __block NSUInteger count = 0;
    [self enumerateRangesInRange:range options:0 usingBlock:^(NSRange part, BOOL *stop) { count += part.length; }];
    return count;
}
- (NSUInteger)firstIndex { return used ? ranges[0].location : NSNotFound; }
- (NSUInteger)lastIndex { return used ? NSMaxRange(ranges[used - 1]) - 1 : NSNotFound; }
- (NSUInteger)indexGreaterThanOrEqualToIndex:(NSUInteger)index {
    NSUInteger at = find_range(self, index);
    return at < used ? MAX(index, ranges[at].location) : NSNotFound;
}
- (NSUInteger)indexGreaterThanIndex:(NSUInteger)index {
    return index >= NSNotFound ? NSNotFound : [self indexGreaterThanOrEqualToIndex:index + 1];
}
- (NSUInteger)indexLessThanOrEqualToIndex:(NSUInteger)index {
    NSUInteger at = find_range(self, index);
    if (at < used && ranges[at].location <= index) return index;
    return at ? NSMaxRange(ranges[at - 1]) - 1 : NSNotFound;
}
- (NSUInteger)indexLessThanIndex:(NSUInteger)index { return index ? [self indexLessThanOrEqualToIndex:index - 1] : NSNotFound; }
- (BOOL)containsIndex:(NSUInteger)index { return index < NSNotFound && [self containsIndexesInRange:NSMakeRange(index, 1)]; }
- (BOOL)containsIndexesInRange:(NSRange)range {
    NSUInteger at = find_range(self, range.location);
    return range.length && at < used && ranges[at].location <= range.location && NSMaxRange(ranges[at]) - range.location >= range.length;
}
- (BOOL)containsIndexes:(NSIndexSet *)other {
    for (NSUInteger i = 0; i < other->used; i++) {
        if (![self containsIndexesInRange:other->ranges[i]]) return NO;
    }
    return YES;
}
- (BOOL)intersectsIndexesInRange:(NSRange)range { return [self countOfIndexesInRange:range] != 0; }
- (NSUInteger)getIndexes:(NSUInteger *)buffer maxCount:(NSUInteger)size inIndexRange:(NSRange *)range {
    NSUInteger end = range ? NSMaxRange(*range) : NSNotFound, count = 0;
    NSUInteger index = [self indexGreaterThanOrEqualToIndex:range ? range->location : 0];
    for (; count < size && index < end; index = [self indexGreaterThanIndex:index]) buffer[count++] = index;
    // What was not copied yet.
    if (range && count) {
        range->location = buffer[count - 1] + 1;
        range->length = end - range->location;
    }
    return count;
}

// ---- Going through ----

- (void)enumerateRangesInRange:(NSRange)range options:(NSUInteger)options usingBlock:(void (^)(NSRange range, BOOL *stop))block {
    if (!block) [NSException raise:NSInvalidArgumentException format:@"The block for the ranges is nil"];
    check_range(range);
    NSUInteger from = find_range(self, range.location), to = from, end = NSMaxRange(range);
    while (to < used && ranges[to].location < end) to++;
    BOOL stop = NO;
    for (NSUInteger i = from; i < to && !stop; i++) {
        NSRange part = ranges[options & REVERSE ? to - 1 - (i - from) : i];
        NSUInteger start = MAX(part.location, range.location);
        block(NSMakeRange(start, MIN(NSMaxRange(part), end) - start), &stop);
    }
}
- (void)enumerateRangesWithOptions:(NSUInteger)options usingBlock:(void (^)(NSRange range, BOOL *stop))block {
    [self enumerateRangesInRange:NSMakeRange(0, NSNotFound) options:options usingBlock:block];
}
- (void)enumerateRangesUsingBlock:(void (^)(NSRange range, BOOL *stop))block { [self enumerateRangesWithOptions:0 usingBlock:block]; }
- (void)enumerateIndexesInRange:(NSRange)range options:(NSUInteger)options usingBlock:(void (^)(NSUInteger index, BOOL *stop))block {
    if (!block) [NSException raise:NSInvalidArgumentException format:@"The block for the indexes is nil"];
    [self enumerateRangesInRange:range options:options usingBlock:^(NSRange part, BOOL *stop) {
        for (NSUInteger i = 0; i < part.length && !*stop; i++) {
            block(options & REVERSE ? NSMaxRange(part) - 1 - i : part.location + i, stop);
        }
    }];
}
- (void)enumerateIndexesWithOptions:(NSUInteger)options usingBlock:(void (^)(NSUInteger index, BOOL *stop))block {
    [self enumerateIndexesInRange:NSMakeRange(0, NSNotFound) options:options usingBlock:block];
}
- (void)enumerateIndexesUsingBlock:(void (^)(NSUInteger index, BOOL *stop))block { [self enumerateIndexesWithOptions:0 usingBlock:block]; }

- (NSUInteger)indexInRange:(NSRange)range options:(NSUInteger)options passingTest:(BOOL (^)(NSUInteger index, BOOL *stop))test {
    __block NSUInteger found = NSNotFound;
    [self enumerateIndexesInRange:range options:options usingBlock:^(NSUInteger index, BOOL *stop) {
        if (!test(index, stop)) return;
        found = index;
        *stop = YES;
    }];
    return found;
}
- (NSUInteger)indexWithOptions:(NSUInteger)options passingTest:(BOOL (^)(NSUInteger index, BOOL *stop))test {
    return [self indexInRange:NSMakeRange(0, NSNotFound) options:options passingTest:test];
}
- (NSUInteger)indexPassingTest:(BOOL (^)(NSUInteger index, BOOL *stop))test { return [self indexWithOptions:0 passingTest:test]; }
- (NSIndexSet *)indexesInRange:(NSRange)range options:(NSUInteger)options passingTest:(BOOL (^)(NSUInteger index, BOOL *stop))test {
    NSMutableIndexSet *found = [NSMutableIndexSet new];
    [self enumerateIndexesInRange:range options:options usingBlock:^(NSUInteger index, BOOL *stop) {
        if (test(index, stop)) [found addIndex:index];
    }];
    return [found copy];
}
- (NSIndexSet *)indexesWithOptions:(NSUInteger)options passingTest:(BOOL (^)(NSUInteger index, BOOL *stop))test {
    return [self indexesInRange:NSMakeRange(0, NSNotFound) options:options passingTest:test];
}
- (NSIndexSet *)indexesPassingTest:(BOOL (^)(NSUInteger index, BOOL *stop))test { return [self indexesWithOptions:0 passingTest:test]; }
@end

@implementation NSMutableIndexSet
- (void)addIndexesInRange:(NSRange)range { add_range(self, range); }
- (void)addIndex:(NSUInteger)index { add_range(self, NSMakeRange(index, 1)); }
- (void)addIndexes:(NSIndexSet *)other {
    NSIndexSet *added = [other copy]; // it can be this set
    for (NSUInteger i = 0; i < added->used; i++) add_range(self, added->ranges[i]);
}
- (void)removeIndexesInRange:(NSRange)range { remove_range(self, range); }
- (void)removeIndex:(NSUInteger)index { remove_range(self, NSMakeRange(index, 1)); }
- (void)removeIndexes:(NSIndexSet *)other {
    NSIndexSet *removed = [other copy];
    for (NSUInteger i = 0; i < removed->used; i++) remove_range(self, removed->ranges[i]);
}
- (void)removeAllIndexes { used = 0; }
- (void)shiftIndexesStartingAtIndex:(NSUInteger)index by:(NSInteger)delta {
    NSUInteger distance = delta < 0 ? -(NSUInteger)delta : (NSUInteger)delta;
    if (delta < 0) {
        // Nothing can move below zero.
        if (index < distance) index = distance;
        remove_range(self, NSMakeRange(index - distance, distance));
    }
    NSIndexSet *moved = [self indexesInRange:NSMakeRange(index, NSNotFound - index) options:0 passingTest:^(NSUInteger at, BOOL *stop) { return YES; }];
    remove_range(self, NSMakeRange(index, NSNotFound - index));
    for (NSUInteger i = 0; i < moved->used; i++) {
        NSRange range = moved->ranges[i];
        range.location += (NSUInteger)delta;
        add_range(self, range);
    }
}
@end

// ---- NSIndexPath ----

@implementation NSIndexPath {
    NSUInteger *indexes;
}
+ (instancetype)indexPathWithIndex:(NSUInteger)index { return [[self alloc] initWithIndex:index]; }
+ (instancetype)indexPathWithIndexes:(const NSUInteger[])indexes length:(NSUInteger)length {
    return [[self alloc] initWithIndexes:indexes length:length];
}
- (instancetype)initWithIndex:(NSUInteger)index { return [self initWithIndexes:&index length:1]; }
- (instancetype)initWithIndexes:(const NSUInteger[])from length:(NSUInteger)length {
    if (!(self = [super init])) return nil;
    indexes = idunn_allocate(length * sizeof *indexes);
    if (length) memcpy(indexes, from, length * sizeof *indexes);
    _length = length;
    return self;
}
- (void)dealloc { free(indexes); }
- (id)copyWithZone:(void *)zone { return self; }
- (NSUInteger)indexAtPosition:(NSUInteger)position { return position < _length ? indexes[position] : NSNotFound; }
- (void)getIndexes:(NSUInteger *)buffer range:(NSRange)range {
    if (range.location > _length || range.length > _length - range.location) {
        [NSException raise:NSRangeException format:@"Range {%lu, %lu} of an index path with %lu nodes", range.location, range.length, _length];
    }
    memcpy(buffer, indexes + range.location, range.length * sizeof *buffer);
}
- (void)getIndexes:(NSUInteger *)buffer { [self getIndexes:buffer range:NSMakeRange(0, _length)]; }
- (NSIndexPath *)indexPathByAddingIndex:(NSUInteger)index {
    NSIndexPath *longer = [[NSIndexPath alloc] initWithIndexes:indexes length:_length];
    longer->indexes = idunn_grow(longer->indexes, (_length + 1) * sizeof *indexes);
    longer->indexes[longer->_length++] = index;
    return longer;
}
- (NSIndexPath *)indexPathByRemovingLastIndex { return [[NSIndexPath alloc] initWithIndexes:indexes length:_length ? _length - 1 : 0]; }
- (NSComparisonResult)compare:(NSIndexPath *)other {
    for (NSUInteger i = 0; i < _length && i < other->_length; i++) {
        if (indexes[i] != other->indexes[i]) return indexes[i] < other->indexes[i] ? NSOrderedAscending : NSOrderedDescending;
    }
    return _length == other->_length ? NSOrderedSame : _length < other->_length ? NSOrderedAscending : NSOrderedDescending;
}
- (BOOL)isEqual:(id)other { return self == other || ([other isKindOfClass:[NSIndexPath class]] && [self compare:other] == NSOrderedSame); }
- (NSUInteger)hash {
    NSUInteger hash = _length;
    for (NSUInteger i = 0; i < _length; i++) hash = hash * 31 + indexes[i];
    return hash;
}
- (NSString *)description {
    NSMutableString *text = [NSMutableString stringWithFormat:@"%@ {length = %lu, path = ", super.description, _length];
    for (NSUInteger i = 0; i < _length; i++) [text appendFormat:@"%s%lu", i ? " - " : "", indexes[i]];
    return [text stringByAppendingString:@"}"];
}
@end
