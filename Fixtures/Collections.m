// Index sets, sorting, and the methods of collections that select or replace many objects.
// Expected values are those of Apple's pages and of the tests of swift-corelibs-foundation.
// Returns 42, or 1 after printing the line of the check that failed.
#include "../Source/Frameworks/Foundation/Foundation.h"

int printf(const char *pattern, ...);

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

// The same steps on an index set and on one BOOL for each index.
static int check_random_index_sets(void) {
    enum { SIZE = 90 };
    BOOL plain[SIZE] = {0};
    NSMutableIndexSet *set = [NSMutableIndexSet indexSet];
    unsigned seed = 7;
#define NEXT(limit) ((seed = seed * 1103515245 + 12345) >> 16) % (limit)
    for (int step = 0; step < 3000; step++) {
        NSUInteger start_of_range = NEXT(70);
        NSRange range = {start_of_range, NEXT(9)};
        unsigned kind = NEXT(5);
        if (kind < 2) [set addIndexesInRange:range];
        else if (kind < 4) [set removeIndexesInRange:range];
        if (kind < 4) {
            for (NSUInteger i = range.location; i < NSMaxRange(range); i++) plain[i] = kind < 2;
        } else {
            NSInteger by = (NSInteger)NEXT(7) - 3;
            [set shiftIndexesStartingAtIndex:range.location by:by];
            BOOL old[SIZE];
            memcpy(old, plain, sizeof old);
            NSInteger start = (NSInteger)range.location;
            if (by < 0 && start < -by) start = -by;
            memset(plain + start + MIN(by, 0), 0, (size_t)(SIZE - start - MIN(by, 0)));
            for (NSInteger i = start; i < SIZE; i++) {
                if (old[i] && i + by < SIZE) plain[i + by] = YES;
            }
            [set removeIndexesInRange:NSMakeRange(80, 20)]; // they would run out of the array
            memset(plain + 80, 0, SIZE - 80);
        }
        NSUInteger count = 0, first = NSNotFound, last = NSNotFound, ranges = 0;
        __block NSUInteger parts = 0;
        for (NSUInteger i = 0; i < SIZE; i++) {
            CHECK([set containsIndex:i] == plain[i]);
            if (!plain[i]) continue;
            count++;
            ranges += !i || !plain[i - 1];
            if (first == NSNotFound) first = i;
            CHECK([set indexLessThanIndex:i] == last && (last == NSNotFound || [set indexGreaterThanIndex:last] == i));
            last = i;
        }
        CHECK(set.count == count && set.firstIndex == first && set.lastIndex == last && [set indexGreaterThanOrEqualToIndex:0] == first);
        [set enumerateRangesUsingBlock:^(NSRange part, BOOL *stop) { parts++; }];
        CHECK(parts == ranges); // none empty, and none touching
    }
    return 0;
}

static int check_index_sets(void) {
    NSMutableIndexSet *set = [NSMutableIndexSet indexSetWithIndexesInRange:NSMakeRange(2, 3)];
    [set addIndex:9];
    CHECK(set.count == 4 && [set containsIndexesInRange:NSMakeRange(2, 3)] && ![set containsIndexesInRange:NSMakeRange(2, 4)]);
    CHECK([set countOfIndexesInRange:NSMakeRange(4, 6)] == 2 && [set intersectsIndexesInRange:NSMakeRange(5, 5)] && ![set intersectsIndexesInRange:NSMakeRange(5, 4)]);
    CHECK([set indexLessThanOrEqualToIndex:8] == 4 && [set indexGreaterThanIndex:9] == NSNotFound && [NSIndexSet indexSet].firstIndex == NSNotFound);
    CHECK([[set description] hasSuffix:@"[number of indexes: 4 (in 2 ranges), indexes: (2-4 9)]"]);
    NSUInteger buffer[3];
    NSRange range = {3, 100};
    CHECK([set getIndexes:buffer maxCount:2 inIndexRange:&range] == 2 && buffer[0] == 3 && buffer[1] == 4 && NSEqualRanges(range, NSMakeRange(5, 98)));
    NSMutableArray *seen = [NSMutableArray array];
    [set enumerateIndexesInRange:NSMakeRange(3, 7) options:2 usingBlock:^(NSUInteger index, BOOL *stop) {
        [seen addObject:@(index)];
        *stop = index == 4;
    }];
    CHECK([seen isEqual:@[ @9, @4 ]]);
    CHECK([[set indexesPassingTest:^BOOL(NSUInteger index, BOOL *stop) { return index & 1; }] isEqual:({
        NSMutableIndexSet *odd = [NSMutableIndexSet indexSetWithIndex:9];
        [odd addIndex:3];
        odd;
    })]);
    NSIndexSet *copy = [set copy];
    [set removeIndexes:set];
    CHECK(!set.count && copy.count == 4 && [copy copy] == copy);
    CHECK([THROWN([set addIndex:NSNotFound]) isEqual:NSRangeException] && [THROWN([copy enumerateRangesUsingBlock:nil]) isEqual:NSInvalidArgumentException]);

    NSUInteger nodes[] = {1, 4, 3};
    NSIndexPath *path = [NSIndexPath indexPathWithIndexes:nodes length:3];
    CHECK(path.length == 3 && [path indexAtPosition:1] == 4 && [path indexAtPosition:3] == NSNotFound);
    CHECK([path compare:path.indexPathByRemovingLastIndex] == NSOrderedDescending && [path compare:[NSIndexPath indexPathWithIndex:2]] == NSOrderedAscending);
    CHECK([[path.indexPathByRemovingLastIndex indexPathByAddingIndex:3] isEqual:path] && [NSIndexPath new].indexPathByRemovingLastIndex.length == 0);
    return check_random_index_sets();
}

static NSInteger by_length(id left, id right, void *context) {
    ++*(int *)context;
    return (NSInteger)[left length] - (NSInteger)[right length];
}
static int check_sorting(void) {
    NSArray *people = @[ @{@"name" : @"b", @"age" : @3}, @{@"name" : @"a", @"age" : @3}, @{@"name" : @"c", @"age" : @1}, @{@"name" : @"d"} ];
    NSSortDescriptor *age = [NSSortDescriptor sortDescriptorWithKey:@"age" ascending:NO], *name = [NSSortDescriptor sortDescriptorWithKey:@"name" ascending:YES];
    CHECK([[[people sortedArrayUsingDescriptors:@[ age, name ]] valueForKey:@"name"] isEqual:@[ @"a", @"b", @"c", @"d" ]]);
    CHECK([[[people sortedArrayUsingDescriptors:@[ age ]] valueForKey:@"name"] isEqual:@[ @"b", @"a", @"c", @"d" ]]); // equal ones keep their order
    CHECK([[[people sortedArrayUsingDescriptors:@[ age.reversedSortDescriptor, name ]] valueForKey:@"name"] isEqual:@[ @"d", @"c", @"a", @"b" ]]);
    NSSortDescriptor *own = [NSSortDescriptor sortDescriptorWithKey:nil ascending:YES comparator:^(id left, id right) { return [right compare:left]; }];
    CHECK([[@[ @1, @3, @2 ] sortedArrayUsingDescriptors:@[ own ]] isEqual:@[ @3, @2, @1 ]] && [[[NSSet setWithArray:@[ @1, @2 ]] sortedArrayUsingDescriptors:@[ own ]] isEqual:@[ @2, @1 ]]);
    CHECK([own compareObject:@1 toObject:@2] == NSOrderedDescending && [age isEqual:[NSSortDescriptor sortDescriptorWithKey:@"age" ascending:NO]] && ![age isEqual:name]);
    int calls = 0;
    CHECK([[@[ @"ccc", @"a", @"bb" ] sortedArrayUsingFunction:by_length context:&calls] isEqual:@[ @"a", @"bb", @"ccc" ]] && calls);
    NSDictionary *scores = @{@"x" : @3, @"y" : @1, @"z" : @2};
    CHECK([[scores keysSortedByValueUsingSelector:@selector(compare:)] isEqual:@[ @"y", @"z", @"x" ]]);
    return 0;
}

static int check_arrays(NSString *folder) {
    enum { FIRST = 1 << 8, LAST = 1 << 9, INSERT = 1 << 10 };
    NSArray *numbers = @[ @0, @1, @2, @2, @3, @4, @4, @6, @7, @7, @7, @8, @9, @9 ];
    NSComparator compare = ^(id left, id right) { return [left compare:right]; };
#define FIND(number, from, length, how) [numbers indexOfObject:@(number) inSortedRange:NSMakeRange(from, length) options:how usingComparator:compare]
    CHECK(FIND(11, 0, 13, 0) == NSNotFound && FIND(7, 0, 5, 0) == NSNotFound && FIND(9, 7, 6, FIRST) == 12 && FIND(2, 1, 7, LAST) == 3);
    CHECK(FIND(2, 0, 5, INSERT | FIRST) == 2 && FIND(9, 7, 6, INSERT | LAST) == 13 && FIND(5, 0, 10, INSERT | LAST) == 7 && FIND(10, 0, 13, INSERT) == 13);
    CHECK([THROWN(FIND(1, 5, 15, 0)) isEqual:NSRangeException] && [THROWN(FIND(1, 0, 3, FIRST | LAST)) isEqual:NSInvalidArgumentException]);

    NSMutableArray *array = [@[ @"one", @"a", @"two", @"b", @"three", @"four" ] mutableCopy];
    NSMutableIndexSet *odd = [NSMutableIndexSet indexSetWithIndex:1];
    [odd addIndex:3];
    CHECK([[array objectsAtIndexes:odd] isEqual:@[ @"a", @"b" ]]);
    [array removeObjectsAtIndexes:odd];
    CHECK([array isEqual:@[ @"one", @"two", @"three", @"four" ]]);
    [array insertObjects:@[ @"a", @"b" ] atIndexes:odd];
    CHECK([array isEqual:@[ @"one", @"a", @"two", @"b", @"three", @"four" ]]);
    [array replaceObjectsAtIndexes:odd withObjects:@[ @"x", @"x" ]];
    CHECK([array indexOfObject:@"x" inRange:NSMakeRange(2, 4)] == 3 && [array indexOfObject:@"x" inRange:NSMakeRange(4, 2)] == NSNotFound);
    [array removeObject:@"x" inRange:NSMakeRange(2, 4)];
    [array removeObjectsInArray:@[ @"one", @"none" ]];
    CHECK([array isEqual:@[ @"x", @"two", @"three", @"four" ]]);
    [array exchangeObjectAtIndex:0 withObjectAtIndex:3];
    [array replaceObjectsInRange:NSMakeRange(1, 1) withObjectsFromArray:@[ @"p", @"q", @"r" ] range:NSMakeRange(1, 2)];
    CHECK([array isEqual:@[ @"four", @"q", @"r", @"three", @"x" ]] && [[array firstObjectCommonWithArray:@[ @"x", @"r" ]] isEqual:@"r"]);
    [array replaceObjectsInRange:NSMakeRange(1, 3) withObjectsFromArray:array];
    CHECK(array.count == 7 && [array[5] isEqual:@"x"] && [array[6] isEqual:@"x"]);
    CHECK([THROWN([array removeObjectsInRange:NSMakeRange(6, 2)]) isEqual:NSRangeException] && [THROWN([array insertObjects:@[] atIndexes:odd]) isEqual:NSInvalidArgumentException]);
    CHECK([THROWN([array removeObjectsAtIndexes:[NSIndexSet indexSetWithIndex:7]]) isEqual:NSRangeException] && array.count == 7);

    __block NSString *text = @"";
    [@[ @"a", @"b", @"c" ] enumerateObjectsWithOptions:2 usingBlock:^(id object, NSUInteger index, BOOL *stop) { text = [text stringByAppendingFormat:@"%@%lu", object, index]; }];
    CHECK([text isEqual:@"c2b1a0"]);
    CHECK([numbers indexOfObjectPassingTest:^BOOL(id object, NSUInteger index, BOOL *stop) { return [object intValue] == 4; }] == 5);
    CHECK([numbers indexesOfObjectsPassingTest:^BOOL(id object, NSUInteger index, BOOL *stop) { return [object intValue] == 7; }].count == 3);
    NSArray *changing = @[ [NSMutableString stringWithString:@"a"], [NSMutableString stringWithString:@"b"] ];
    NSArray *copied = [[NSArray alloc] initWithArray:changing copyItems:YES];
    [changing makeObjectsPerformSelector:@selector(appendString:) withObject:@"!"];
    CHECK([changing[1] isEqual:@"b!"] && [copied[1] isEqual:@"b"]);

    NSURL *file = [NSURL fileURLWithPath:[folder stringByAppendingPathComponent:@"list.plist"]];
    NSError *error = nil;
    CHECK([numbers writeToURL:file error:&error] && [[NSArray arrayWithContentsOfURL:file error:&error] isEqual:numbers] && !error);
    CHECK(![NSDictionary dictionaryWithContentsOfURL:file error:&error] && error.code == NSPropertyListReadCorruptError);
    CHECK([[NSMutableArray arrayWithContentsOfFile:file.path] isKindOfClass:[NSMutableArray class]] && ![NSArray arrayWithContentsOfFile:folder]);
    CHECK(![@[ [NSNull null] ] writeToFile:file.path atomically:YES]);
    return 0;
}

static int check_sets_and_dictionaries(void) {
    NSSet *set = [NSSet setWithArray:@[ @1, @2, @3 ]];
    CHECK([[set setByAddingObject:@4] count] == 4 && [[set setByAddingObjectsFromArray:@[ @3, @5 ]] count] == 4 && set.count == 3);
    CHECK([[set objectsPassingTest:^BOOL(id object, BOOL *stop) { return [object intValue] > 1; }] isEqual:[NSSet setWithArray:@[ @2, @3 ]]]);
    __block int count = 0;
    [set enumerateObjectsUsingBlock:^(id object, BOOL *stop) { *stop = ++count == 2; }];
    CHECK(count == 2);

    NSDictionary *entries = [NSDictionary dictionaryWithObjects:@[ @1, @2, @1 ] forKeys:@[ @"a", @"b", @"c" ]];
    CHECK([[[entries allKeysForObject:@1] sortedArrayUsingSelector:@selector(compare:)] isEqual:@[ @"a", @"c" ]] && entries.objectEnumerator.allObjects.count == 3);
    CHECK([[entries objectsForKeys:@[ @"b", @"x" ] notFoundMarker:[NSNull null]] isEqual:@[ @2, [NSNull null] ]]);
    CHECK([[entries keysOfEntriesPassingTest:^BOOL(id key, id object, BOOL *stop) { return [object intValue] == 2; }] isEqual:[NSSet setWithObject:@"b"]]);
    CHECK([THROWN([NSDictionary dictionaryWithObjects:@[ @1 ] forKeys:@[]]) isEqual:NSInvalidArgumentException]);
    CHECK([[@{@"a\"b" : @"c"} descriptionInStringsFileFormat] isEqual:@"\"a\\\"b\" = \"c\";\n"]);
    NSMutableDictionary *changing = [[NSMutableDictionary alloc] initWithObjectsAndKeys:@1, @"a", @2, @"b", @3, @"c", nil];
    [changing removeObjectsForKeys:@[ @"a", @"none" ]];
    CHECK([changing isEqual:@{@"b" : @2, @"c" : @3}]);

    NSMutableOrderedSet *ordered = [NSMutableOrderedSet orderedSetWithObjects:@"3", @"1", @"3", @"2", nil];
    NSArray *array = ordered.array;
    CHECK(ordered.count == 3 && [ordered indexOfObject:@"1"] == 1 && [ordered indexOfObject:@"x"] == NSNotFound && [ordered[0] isEqual:@"3"]);
    [ordered addObject:@"4"];
    [ordered addObject:@"1"];
    CHECK([array isEqual:@[ @"3", @"1", @"2", @"4" ]] && [ordered.set isEqual:[NSSet setWithArray:array]]); // both follow
    [ordered moveObjectsAtIndexes:[NSIndexSet indexSetWithIndexesInRange:NSMakeRange(0, 2)] toIndex:1];
    CHECK([array isEqual:@[ @"2", @"3", @"1", @"4" ]]);
    [ordered replaceObjectAtIndex:0 withObject:@"5"];
    [ordered setObject:@"6" atIndex:4];
    CHECK(![ordered containsObject:@"2"] && [ordered containsObject:@"5"] && [ordered.lastObject isEqual:@"6"] && [THROWN([ordered objectAtIndex:5]) isEqual:NSRangeException]);
    [ordered minusSet:[NSSet setWithArray:@[ @"3", @"6" ]]];
    [ordered sortUsingComparator:^(id left, id right) { return [left compare:right]; }];
    CHECK([ordered isEqual:[NSOrderedSet orderedSetWithArray:@[ @"1", @"4", @"5" ]]] && ![ordered isEqual:ordered.reversedOrderedSet]);
    [ordered intersectSet:[NSSet setWithObject:@"4"]];
    CHECK(ordered.count == 1 && [ordered isSubsetOfSet:[NSSet setWithArray:@[ @"4", @"9" ]]] && ![ordered containsObject:@"5"]);

    NSCountedSet *counted = [[NSCountedSet alloc] initWithArray:@[ @"a", @"b", @"a" ]];
    CHECK(counted.count == 2 && [counted countForObject:@"a"] == 2 && [counted countForObject:@"c"] == 0 && [[counted copy] countForObject:@"a"] == 2);
    [counted removeObject:@"a"];
    CHECK([counted containsObject:@"a"] && [counted countForObject:@"a"] == 1);
    [counted removeObject:@"a"];
    CHECK(![counted containsObject:@"a"] && counted.count == 1);
    return 0;
}

@interface Leaving : NSObject {
    @public
    NSHashTable *table;
}
@end
@implementation Leaving
- (void)dealloc { [table removeObject:self]; }
@end

static int check_pointers(void) {
    NSHashTable *weak = [NSHashTable weakObjectsHashTable];
    NSPointerArray *pointers = [NSPointerArray weakObjectsPointerArray];
    NSObject *stays = [NSObject new];
    @autoreleasepool {
        for (int i = 0; i < 40; i++) {
            Leaving *goes = [Leaving new];
            if (i & 1) goes->table = weak; // half of them take themselves out
            [weak addObject:goes];
            [pointers addPointer:(__bridge void *)goes];
        }
        [weak addObject:stays];
        [weak addObject:stays];
        [pointers insertPointer:(__bridge void *)stays atIndex:1];
    }
    CHECK(weak.count == 1 && weak.anyObject == stays && [weak containsObject:stays] && weak.allObjects.count == 1);
    CHECK(pointers.count == 41 && ![pointers pointerAtIndex:0] && [pointers pointerAtIndex:1] == (__bridge void *)stays && pointers.allObjects.count == 1);
    [pointers compact];
    CHECK(pointers.count == 1);
    pointers.count = 3;
    [pointers removePointerAtIndex:0];
    CHECK(pointers.count == 2 && ![pointers pointerAtIndex:1] && [THROWN([pointers pointerAtIndex:2]) isEqual:NSRangeException]);

    NSHashTable *equal = [NSHashTable hashTableWithOptions:0], *same = [NSHashTable hashTableWithOptions:2 << 8];
    NSString *first = [NSMutableString stringWithString:@"text"], *second = [NSMutableString stringWithString:@"text"];
    [equal addObject:first];
    [same addObject:first];
    CHECK([equal containsObject:second] && [equal member:second] == first && ![same containsObject:second] && [same containsObject:first]);
    [equal addObject:second];
    [same addObject:second];
    CHECK(equal.count == 1 && same.count == 2);
    // Numbers instead of objects. Nothing may send them a message.
    NSHashTable *raw = [NSHashTable hashTableWithOptions:2 | 1 << 8];
    [raw addObject:(__bridge id)(void *)0x1230];
    CHECK([raw containsObject:(__bridge id)(void *)0x1230] && ![raw containsObject:(__bridge id)(void *)0x1240]);
    return 0;
}

static int check_map_tables(void) {
    NSObject *key = [NSObject new]; // cannot be copied
    NSMutableString *text = [@"a" mutableCopy];
    NSMapTable *map = [NSMapTable strongToStrongObjectsMapTable];
    [map setObject:@1 forKey:key];
    [map setObject:@2 forKey:text];
    [map setObject:@3 forKey:@"a"];
    CHECK(map.count == 2 && [[map objectForKey:key] isEqual:@1] && [[map objectForKey:text] isEqual:@3] && ![map objectForKey:@"b"]);
    NSUInteger seen = 0;
    for (id one in map) seen += one == key || [one isEqual:@"a"];
    CHECK(seen == 2 && map.keyEnumerator.allObjects.count == 2 && [[NSSet setWithArray:map.objectEnumerator.allObjects] isEqual:[NSSet setWithObjects:@1, @3, nil]]);
    NSMapTable *copy = [map copy];
    [map removeObjectForKey:key];
    CHECK(map.count == 1 && ![map objectForKey:key]);
    CHECK(copy.count == 2 && [[copy objectForKey:key] isEqual:@1] && [[copy objectForKey:@"a"] isEqual:@3]);
    [map removeAllObjects];
    CHECK(!map.count && ![map objectForKey:@"a"]);

    // By address, so equal strings are different keys.
    map = [NSMapTable mapTableWithKeyOptions:NSPointerFunctionsObjectPointerPersonality valueOptions:0];
    [map setObject:@1 forKey:text];
    CHECK([map objectForKey:text] && ![map objectForKey:@"a"]);

    // Keys that are no objects, as FBSDKSwizzler has them. Nothing may touch what they lead to.
    static const long places[100] = {[1] = 0x6974706f3a4c5255};
    map = [NSMapTable mapTableWithKeyOptions:NSPointerFunctionsOpaqueMemory | NSPointerFunctionsOpaquePersonality
                                valueOptions:NSPointerFunctionsObjectPointerPersonality];
#define PLACE(i) ((__bridge __unsafe_unretained id)(const void *)&places[i])
    for (int i = 0; i < 100; i++) [map setObject:@(i) forKey:PLACE(i)];
    [map setObject:@"one" forKey:PLACE(1)];
    [map removeObjectForKey:PLACE(2)];
    CHECK(map.count == 99 && [[map objectForKey:PLACE(1)] isEqual:@"one"] && [[map objectForKey:PLACE(99)] isEqual:@99]);
    CHECK(![map objectForKey:PLACE(2)] && [[[map copy] objectForKey:PLACE(3)] isEqual:@3]);
    seen = 0;
    for (__unsafe_unretained id one in map) seen += (const long *)(__bridge const void *)one - places;
    CHECK(seen == 99 * 100 / 2 - 2);

    // Objects that the table does not hold, by address and by what they say
    map = [NSMapTable mapTableWithKeyOptions:NSPointerFunctionsOpaqueMemory | NSPointerFunctionsObjectPointerPersonality valueOptions:0];
    [map setObject:@1 forKey:text];
    CHECK([[map objectForKey:text] isEqual:@1] && ![map objectForKey:@"a"] && map.keyEnumerator.nextObject == text);
    [map removeObjectForKey:text];
    CHECK(!map.count);
    map = [NSMapTable mapTableWithKeyOptions:NSPointerFunctionsOpaqueMemory valueOptions:0];
    [map setObject:@1 forKey:text];
    CHECK([[map objectForKey:@"a"] isEqual:@1]);

    // Weak keys and values take their entries with them.
    NSMapTable *keys = [NSMapTable weakToStrongObjectsMapTable], *values = [NSMapTable strongToWeakObjectsMapTable];
    @autoreleasepool {
        for (int i = 0; i < 100; i++) {
            [keys setObject:@(i) forKey:[NSObject new]];
            [values setObject:[NSObject new] forKey:@(i)];
        }
    }
    [keys setObject:@1 forKey:key];
    [values setObject:key forKey:@1];
    CHECK(keys.keyEnumerator.allObjects.count == 1 && [[keys objectForKey:key] isEqual:@1]);
    CHECK(values.objectEnumerator.allObjects.count == 1 && [values objectForKey:@1] == key && ![values objectForKey:@2]);
    return 0;
}

int main(int count, char **arguments) {
    @autoreleasepool {
        int line = check_index_sets();
        if (!line) line = check_sorting();
        if (!line) line = check_arrays(NSTemporaryDirectory());
        if (!line) line = check_sets_and_dictionaries();
        if (!line) line = check_pointers();
        if (!line) line = check_map_tables();
        if (line) printf("line %d\n", line);
        return line ? 1 : 42;
    }
}
