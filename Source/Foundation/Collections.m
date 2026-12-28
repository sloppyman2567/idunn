// The methods of arrays, sets and dictionaries that select, replace or store many objects.
#include "Foundation.h"

enum { REVERSE = 2 }; // NSEnumerationReverse; what may run at once runs in order here

static void check_part(NSArray *array, NSRange range) {
    NSUInteger count = array.count;
    if (range.location > count || range.length > count - range.location) {
        [NSException raise:NSRangeException format:@"Range {%lu, %lu} of an array with %lu objects", range.location, range.length, count];
    }
}
static void check_not_nil(id object, SEL name) {
    if (!object) [NSException raise:NSInvalidArgumentException format:@"nil argument for %s", sel_getName(name)];
}
static NSIndexSet *all_indexes(NSArray *array) { return [NSIndexSet indexSetWithIndexesInRange:NSMakeRange(0, array.count)]; }

static NSString *indented(NSString *text, NSUInteger level) {
    NSString *space = [@"" stringByPaddingToLength:4 * level withString:@" " startingAtIndex:0];
    return [space stringByAppendingString:[text stringByReplacingOccurrencesOfString:@"\n" withString:[@"\n" stringByAppendingString:space]]];
}

// ---- Files ----

static BOOL write_list(id list, NSURL *url, NSUInteger options, NSError **error) {
    enum { XML = 100 };
    NSData *data = [NSPropertyListSerialization dataWithPropertyList:list format:XML options:0 error:error];
    return data && [data writeToURL:url options:options error:error];
}
static id read_list(NSURL *url, Class class, NSError **error) {
    NSData *data = [NSData dataWithContentsOfURL:url options:0 error:error];
    id list = data ? [NSPropertyListSerialization propertyListWithData:data options:0 format:NULL error:error] : nil;
    if (!list || [list isKindOfClass:class]) return list;
    if (error) *error = [NSError errorWithDomain:NSCocoaErrorDomain code:NSPropertyListReadCorruptError userInfo:nil];
    return nil;
}
#define WRITING                                                                                                       \
    -(BOOL)writeToURL : (NSURL *)url error : (NSError **)error { return write_list(self, url, 0, error); }            \
    -(BOOL)writeToURL : (NSURL *)url atomically : (BOOL)atomically { return write_list(self, url, atomically, NULL); } \
    -(BOOL)writeToFile : (NSString *)path atomically : (BOOL)atomically {                                             \
        return path && write_list(self, [NSURL fileURLWithPath:path], atomically, NULL);                              \
    }

// ---- NSArray ----

@implementation NSArray (Selecting)
WRITING
- (instancetype)initWithContentsOfURL:(NSURL *)url error:(NSError **)error {
    NSArray *list = read_list(url, [NSArray class], error);
    return list ? [self initWithArray:list] : nil;
}
- (instancetype)initWithContentsOfURL:(NSURL *)url { return [self initWithContentsOfURL:url error:NULL]; }
- (instancetype)initWithContentsOfFile:(NSString *)path { return path ? [self initWithContentsOfURL:[NSURL fileURLWithPath:path] error:NULL] : nil; }
+ (instancetype)arrayWithContentsOfURL:(NSURL *)url error:(NSError **)error { return [[self alloc] initWithContentsOfURL:url error:error]; }
+ (instancetype)arrayWithContentsOfURL:(NSURL *)url { return [[self alloc] initWithContentsOfURL:url]; }
+ (instancetype)arrayWithContentsOfFile:(NSString *)path { return [[self alloc] initWithContentsOfFile:path]; }
- (instancetype)initWithArray:(NSArray *)array copyItems:(BOOL)copies {
    if (!copies) return [self initWithArray:array];
    NSMutableArray *objects = [NSMutableArray arrayWithCapacity:array.count];
    for (id object in array) [objects addObject:[object copy]];
    return [self initWithArray:objects];
}
- (NSString *)descriptionWithLocale:(id)locale { return self.description; }
- (NSString *)descriptionWithLocale:(id)locale indent:(NSUInteger)level { return indented(self.description, level); }

- (NSArray *)objectsAtIndexes:(NSIndexSet *)indexes {
    if (!indexes) [NSException raise:NSRangeException format:@"The indexes for an array are nil"];
    NSMutableArray *objects = [NSMutableArray arrayWithCapacity:indexes.count];
    [indexes enumerateIndexesUsingBlock:^(NSUInteger index, BOOL *stop) { [objects addObject:[self objectAtIndex:index]]; }];
    return [objects copy];
}
- (id)firstObjectCommonWithArray:(NSArray *)other {
    for (id object in self) {
        if ([other containsObject:object]) return object;
    }
    return nil;
}
- (NSUInteger)indexOfObject:(id)object inRange:(NSRange)range {
    check_part(self, range);
    for (NSUInteger i = range.location; i < NSMaxRange(range); i++) {
        if ([[self objectAtIndex:i] isEqual:object]) return i;
    }
    return NSNotFound;
}
- (NSUInteger)indexOfObjectIdenticalTo:(id)object inRange:(NSRange)range {
    check_part(self, range);
    for (NSUInteger i = range.location; i < NSMaxRange(range); i++) {
        if ([self objectAtIndex:i] == object) return i;
    }
    return NSNotFound;
}
// The rules for equal objects are those of NSArray.swift in swift-corelibs-foundation.
- (NSUInteger)indexOfObject:(id)object inSortedRange:(NSRange)range options:(NSUInteger)options usingComparator:(NSComparator)compare {
    enum { FIRST_EQUAL = 1 << 8, LAST_EQUAL = 1 << 9, INSERTION_INDEX = 1 << 10 };
    check_part(self, range);
    if (!object || !compare || (options & FIRST_EQUAL && options & LAST_EQUAL)) {
        [NSException raise:NSInvalidArgumentException format:@"Searching needs an object, a block, and only one of the equal objects"];
    }
    NSUInteger low = range.location, high = NSMaxRange(range), found = NSNotFound;
    while (low < high) {
        NSUInteger middle = low + (high - low) / 2;
        NSComparisonResult order = compare([self objectAtIndex:middle], object);
        if (order == NSOrderedSame) {
            found = middle;
            if (!(options & (FIRST_EQUAL | LAST_EQUAL))) return found;
            order = options & FIRST_EQUAL ? NSOrderedDescending : NSOrderedAscending;
        }
        if (order == NSOrderedAscending) low = middle + 1;
        else high = middle;
    }
    // Now `low` is the place before the first equal object, or after the last one.
    return options & INSERTION_INDEX ? low : found;
}

- (void)enumerateObjectsAtIndexes:(NSIndexSet *)indexes options:(NSUInteger)options usingBlock:(void (^)(id, NSUInteger, BOOL *))block {
    check_not_nil(indexes, _cmd);
    check_not_nil(block, _cmd);
    [indexes enumerateIndexesWithOptions:options usingBlock:^(NSUInteger index, BOOL *stop) { block([self objectAtIndex:index], index, stop); }];
}
- (void)enumerateObjectsWithOptions:(NSUInteger)options usingBlock:(void (^)(id, NSUInteger, BOOL *))block {
    [self enumerateObjectsAtIndexes:all_indexes(self) options:options usingBlock:block];
}
- (NSUInteger)indexOfObjectAtIndexes:(NSIndexSet *)indexes options:(NSUInteger)options passingTest:(BOOL (^)(id, NSUInteger, BOOL *))test {
    check_not_nil(indexes, _cmd);
    return [indexes indexWithOptions:options passingTest:^(NSUInteger index, BOOL *stop) { return test([self objectAtIndex:index], index, stop); }];
}
- (NSUInteger)indexOfObjectWithOptions:(NSUInteger)options passingTest:(BOOL (^)(id, NSUInteger, BOOL *))test {
    return [self indexOfObjectAtIndexes:all_indexes(self) options:options passingTest:test];
}
- (NSUInteger)indexOfObjectPassingTest:(BOOL (^)(id, NSUInteger, BOOL *))test { return [self indexOfObjectWithOptions:0 passingTest:test]; }
- (NSIndexSet *)indexesOfObjectsAtIndexes:(NSIndexSet *)indexes options:(NSUInteger)options passingTest:(BOOL (^)(id, NSUInteger, BOOL *))test {
    check_not_nil(indexes, _cmd);
    return [indexes indexesWithOptions:options passingTest:^(NSUInteger index, BOOL *stop) { return test([self objectAtIndex:index], index, stop); }];
}
- (NSIndexSet *)indexesOfObjectsWithOptions:(NSUInteger)options passingTest:(BOOL (^)(id, NSUInteger, BOOL *))test {
    return [self indexesOfObjectsAtIndexes:all_indexes(self) options:options passingTest:test];
}
- (NSIndexSet *)indexesOfObjectsPassingTest:(BOOL (^)(id, NSUInteger, BOOL *))test { return [self indexesOfObjectsWithOptions:0 passingTest:test]; }

- (void)makeObjectsPerformSelector:(SEL)selector {
    if (!selector) [NSException raise:NSInvalidArgumentException format:@"The selector for an array's objects is NULL"];
    for (id object in self) ((void (*)(id, SEL))objc_msgSend)(object, selector);
}
- (void)makeObjectsPerformSelector:(SEL)selector withObject:(id)argument {
    if (!selector) [NSException raise:NSInvalidArgumentException format:@"The selector for an array's objects is NULL"];
    for (id object in self) ((void (*)(id, SEL, id))objc_msgSend)(object, selector, argument);
}
@end

@implementation NSMutableArray (Replacing)
- (void)exchangeObjectAtIndex:(NSUInteger)first withObjectAtIndex:(NSUInteger)second {
    id object = [self objectAtIndex:first];
    [self replaceObjectAtIndex:first withObject:[self objectAtIndex:second]];
    [self replaceObjectAtIndex:second withObject:object];
}
- (void)insertObjects:(NSArray *)objects atIndexes:(NSIndexSet *)indexes {
    check_not_nil(indexes, _cmd);
    if (objects.count != indexes.count) {
        [NSException raise:NSInvalidArgumentException format:@"%lu objects for %lu indexes", objects.count, indexes.count];
    }
    __block NSUInteger next = 0;
    [indexes enumerateIndexesUsingBlock:^(NSUInteger index, BOOL *stop) { [self insertObject:[objects objectAtIndex:next++] atIndex:index]; }];
}
- (void)removeObjectsAtIndexes:(NSIndexSet *)indexes {
    check_not_nil(indexes, _cmd);
    if (indexes.count && indexes.lastIndex >= self.count) {
        [NSException raise:NSRangeException format:@"Index %lu of an array with %lu objects", indexes.lastIndex, self.count];
    }
    [indexes enumerateIndexesWithOptions:REVERSE usingBlock:^(NSUInteger index, BOOL *stop) { [self removeObjectAtIndex:index]; }];
}
- (void)replaceObjectsAtIndexes:(NSIndexSet *)indexes withObjects:(NSArray *)objects {
    check_not_nil(indexes, _cmd);
    check_not_nil(objects, _cmd);
    if (objects.count != indexes.count) {
        [NSException raise:NSInvalidArgumentException format:@"%lu objects for %lu indexes", objects.count, indexes.count];
    }
    __block NSUInteger next = 0;
    [indexes enumerateIndexesUsingBlock:^(NSUInteger index, BOOL *stop) { [self replaceObjectAtIndex:index withObject:[objects objectAtIndex:next++]]; }];
}
- (void)removeObjectsInRange:(NSRange)range {
    check_part(self, range);
    for (NSUInteger i = NSMaxRange(range); i > range.location; i--) [self removeObjectAtIndex:i - 1];
}
- (void)removeObject:(id)object inRange:(NSRange)range {
    check_part(self, range);
    for (NSUInteger i = NSMaxRange(range); i > range.location; i--) {
        if ([[self objectAtIndex:i - 1] isEqual:object]) [self removeObjectAtIndex:i - 1];
    }
}
- (void)removeObjectIdenticalTo:(id)object inRange:(NSRange)range {
    check_part(self, range);
    for (NSUInteger i = NSMaxRange(range); i > range.location; i--) {
        if ([self objectAtIndex:i - 1] == object) [self removeObjectAtIndex:i - 1];
    }
}
- (void)removeObjectsInArray:(NSArray *)other {
    NSSet *removed = [NSSet setWithArray:other];
    for (NSUInteger i = self.count; i; i--) {
        if ([removed containsObject:[self objectAtIndex:i - 1]]) [self removeObjectAtIndex:i - 1];
    }
}
- (void)replaceObjectsInRange:(NSRange)range withObjectsFromArray:(NSArray *)other {
    NSArray *objects = [other copy]; // it can be this array
    [self removeObjectsInRange:range];
    for (id object in objects) [self insertObject:object atIndex:range.location++];
}
- (void)replaceObjectsInRange:(NSRange)range withObjectsFromArray:(NSArray *)other range:(NSRange)part {
    [self replaceObjectsInRange:range withObjectsFromArray:[other subarrayWithRange:part]];
}
- (void)setArray:(NSArray *)other {
    if (other != self) [self replaceObjectsInRange:NSMakeRange(0, self.count) withObjectsFromArray:other];
}
@end

// ---- NSSet ----

@implementation NSSet (Selecting)
- (instancetype)initWithObjects:(id)first, ... {
    NSMutableArray *objects = [NSMutableArray array];
    va_list arguments;
    va_start(arguments, first);
    for (id object = first; object; object = va_arg(arguments, id)) [objects addObject:object];
    va_end(arguments);
    return [self initWithArray:objects];
}
- (instancetype)initWithSet:(NSSet *)set copyItems:(BOOL)copies {
    return [self initWithArray:copies ? [[NSArray alloc] initWithArray:set.allObjects copyItems:YES] : set.allObjects];
}
- (NSString *)descriptionWithLocale:(id)locale { return self.description; }
- (NSSet *)setByAddingObject:(id)object { return [self setByAddingObjectsFromArray:@[ object ]]; }
- (NSSet *)setByAddingObjectsFromSet:(NSSet *)other { return [self setByAddingObjectsFromArray:other.allObjects]; }
- (NSSet *)setByAddingObjectsFromArray:(NSArray *)other {
    NSMutableSet *result = [NSMutableSet setWithSet:self];
    [result addObjectsFromArray:other];
    return [result copy];
}
- (void)enumerateObjectsWithOptions:(NSUInteger)options usingBlock:(void (^)(id object, BOOL *stop))block {
    check_not_nil(block, _cmd);
    BOOL stop = NO;
    for (id object in self) {
        block(object, &stop);
        if (stop) break;
    }
}
- (void)enumerateObjectsUsingBlock:(void (^)(id object, BOOL *stop))block { [self enumerateObjectsWithOptions:0 usingBlock:block]; }
- (NSSet *)objectsWithOptions:(NSUInteger)options passingTest:(BOOL (^)(id object, BOOL *stop))test {
    NSMutableSet *found = [NSMutableSet set];
    [self enumerateObjectsWithOptions:options usingBlock:^(id object, BOOL *stop) {
        if (test(object, stop)) [found addObject:object];
    }];
    return [found copy];
}
- (NSSet *)objectsPassingTest:(BOOL (^)(id object, BOOL *stop))test { return [self objectsWithOptions:0 passingTest:test]; }
- (void)makeObjectsPerformSelector:(SEL)selector { [self.allObjects makeObjectsPerformSelector:selector]; }
- (void)makeObjectsPerformSelector:(SEL)selector withObject:(id)argument { [self.allObjects makeObjectsPerformSelector:selector withObject:argument]; }
@end
@implementation NSMutableSet (Replacing)
- (void)setSet:(NSSet *)other {
    if (other == self) return;
    [self removeAllObjects];
    [self unionSet:other];
}
@end

// ---- NSDictionary ----

@implementation NSDictionary (Selecting)
WRITING
- (instancetype)initWithObjects:(NSArray *)objects forKeys:(NSArray *)keys {
    if (objects.count != keys.count) {
        [NSException raise:NSInvalidArgumentException format:@"count of objects (%lu) differs from count of keys (%lu)", objects.count, keys.count];
    }
    NSMutableDictionary *entries = [NSMutableDictionary dictionaryWithCapacity:keys.count];
    for (NSUInteger i = 0; i < keys.count; i++) [entries setObject:objects[i] forKey:keys[i]];
    return [self initWithDictionary:entries];
}
+ (instancetype)dictionaryWithObjects:(NSArray *)objects forKeys:(NSArray *)keys { return [[self alloc] initWithObjects:objects forKeys:keys]; }
- (instancetype)initWithObjectsAndKeys:(id)first, ... {
    NSMutableDictionary *entries = [NSMutableDictionary dictionary];
    va_list arguments;
    va_start(arguments, first);
    for (id object = first; object; object = va_arg(arguments, id)) [entries setObject:object forKey:va_arg(arguments, id)];
    va_end(arguments);
    return [self initWithDictionary:entries];
}
- (instancetype)initWithDictionary:(NSDictionary *)other copyItems:(BOOL)copies {
    if (!copies) return [self initWithDictionary:other];
    return [self initWithObjects:[[NSArray alloc] initWithArray:other.allValues copyItems:YES] forKeys:other.allKeys];
}
- (instancetype)initWithContentsOfURL:(NSURL *)url error:(NSError **)error {
    NSDictionary *list = read_list(url, [NSDictionary class], error);
    return list ? [self initWithDictionary:list] : nil;
}
+ (instancetype)dictionaryWithContentsOfURL:(NSURL *)url error:(NSError **)error { return [[self alloc] initWithContentsOfURL:url error:error]; }
- (NSString *)descriptionWithLocale:(id)locale { return self.description; }
- (NSString *)descriptionWithLocale:(id)locale indent:(NSUInteger)level { return indented(self.description, level); }
- (NSString *)descriptionInStringsFileFormat {
    NSMutableString *text = [NSMutableString string];
    for (id key in self) {
        NSString *entry[] = {[key description], [self[key] description]};
        for (int i = 0; i < 2; i++) {
            NSString *escaped = [entry[i] stringByReplacingOccurrencesOfString:@"\\" withString:@"\\\\"];
            [text appendFormat:i ? @"\"%@\";\n" : @"\"%@\" = ", [escaped stringByReplacingOccurrencesOfString:@"\"" withString:@"\\\""]];
        }
    }
    return [text copy];
}
- (NSEnumerator *)objectEnumerator { return self.allValues.objectEnumerator; }
- (NSArray *)allKeysForObject:(id)object {
    NSMutableArray *keys = [NSMutableArray array];
    for (id key in self) {
        if ([self[key] isEqual:object]) [keys addObject:key];
    }
    return [keys copy];
}
- (NSArray *)objectsForKeys:(NSArray *)keys notFoundMarker:(id)marker {
    NSMutableArray *objects = [NSMutableArray arrayWithCapacity:keys.count];
    for (id key in keys) {
        id object = self[key];
        [objects addObject:object ? object : marker];
    }
    return [objects copy];
}
- (void)enumerateKeysAndObjectsWithOptions:(NSUInteger)options usingBlock:(void (^)(id key, id object, BOOL *stop))block {
    [self enumerateKeysAndObjectsUsingBlock:block];
}
- (NSSet *)keysOfEntriesWithOptions:(NSUInteger)options passingTest:(BOOL (^)(id key, id object, BOOL *stop))test {
    NSMutableSet *keys = [NSMutableSet set];
    [self enumerateKeysAndObjectsUsingBlock:^(id key, id object, BOOL *stop) {
        if (test(key, object, stop)) [keys addObject:key];
    }];
    return [keys copy];
}
- (NSSet *)keysOfEntriesPassingTest:(BOOL (^)(id key, id object, BOOL *stop))test { return [self keysOfEntriesWithOptions:0 passingTest:test]; }
@end
@implementation NSMutableDictionary (Replacing)
- (void)removeObjectsForKeys:(NSArray *)keys {
    for (id key in keys) [self removeObjectForKey:key];
}
- (void)setDictionary:(NSDictionary *)other {
    if (other == self) return;
    [self removeAllObjects];
    [self addEntriesFromDictionary:other];
}
@end
