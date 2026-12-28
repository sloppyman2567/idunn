// NSDictionary and NSMutableDictionary.
#include "Foundation.h"

// What [NSDictionary alloc] and [NSMutableDictionary alloc] give. A program's own
// subclasses answer `count`, `objectForKey:` and `keyEnumerator`.
@interface IdunnDictionary : NSDictionary {
    struct table table;
}
@end
@interface IdunnMutableDictionary : NSMutableDictionary {
    struct table table;
}
@end

@implementation NSDictionary
+ (instancetype)allocWithZone:(void *)zone {
    if (self == [NSDictionary class]) return (id)[IdunnDictionary allocWithZone:zone];
    return [super allocWithZone:zone];
}
+ (instancetype)alloc {
    return [self allocWithZone:NULL];
}
- (instancetype)initWithObjects:(const id[])objects
                        forKeys:(const id<NSCopying>[])keys
                          count:(NSUInteger)count {
    return [self init];
}
- (NSUInteger)count {
    [self doesNotRecognizeSelector:_cmd];
    return 0;
}
- (id)objectForKey:(id)key {
    [self doesNotRecognizeSelector:_cmd];
    return nil;
}
- (NSEnumerator *)keyEnumerator {
    [self doesNotRecognizeSelector:_cmd];
    return nil;
}
- (NSUInteger)countByEnumeratingWithState:(NSFastEnumerationState *)state
                                  objects:(__unsafe_unretained id *)buffer
                                    count:(NSUInteger)size {
    if (!state->state) { // the pool around the loop keeps the enumerator
        __autoreleasing NSEnumerator *keys = [self keyEnumerator];
        state->extra[0] = (unsigned long)(__bridge void *)keys;
    }
    NSEnumerator *keys = (__bridge NSEnumerator *)(void *)state->extra[0];
    return [keys countByEnumeratingWithState:state objects:buffer count:size];
}
- (id)copyWithZone:(void *)zone {
    return [[NSDictionary alloc] initWithDictionary:self];
}
- (id)mutableCopyWithZone:(void *)zone {
    return [[NSMutableDictionary alloc] initWithDictionary:self];
}
- (BOOL)isEqual:(id)object {
    return object == self ||
           ([object isKindOfClass:[NSDictionary class]] && [self isEqualToDictionary:object]);
}
- (NSUInteger)hash {
    return self.count;
}
- (NSString *)description {
    NSMutableString *text = [NSMutableString stringWithString:@"{"];
    NSArray *keys = self.allKeys;
    if ([keys.firstObject isKindOfClass:[NSString class]]) {
        keys = [keys sortedArrayUsingComparator:^(id left, id right) {
            return [[left description] compare:[right description]];
        }];
    }
    for (id key in keys) {
        NSString *value = [[self[key] description] stringByReplacingOccurrencesOfString:@"\n" withString:@"\n    "];
        [text appendFormat:@"\n    %@ = %@;", key, value];
    }
    [text appendString:@"\n}"];
    return text;
}
- (id)valueForKey:(NSString *)key {
    if ([key hasPrefix:@"@"]) return [super valueForKey:[key substringFromIndex:1]];
    return [self objectForKey:key];
}
@end

@implementation NSDictionary (Using)
+ (instancetype)dictionary {
    return [[self alloc] init];
}
+ (instancetype)dictionaryWithObject:(id)object forKey:(id)key {
    return [[self alloc] initWithObjects:&object forKeys:&key count:1];
}
+ (instancetype)dictionaryWithObjects:(const id[])objects
                              forKeys:(const id<NSCopying>[])keys
                                count:(NSUInteger)count {
    return [[self alloc] initWithObjects:objects forKeys:keys count:count];
}
+ (instancetype)dictionaryWithObjectsAndKeys:(id)first, ... {
    NSMutableDictionary *result = [NSMutableDictionary dictionary];
    va_list more;
    va_start(more, first);
    for (id object = first; object; object = va_arg(more, id)) {
        [result setObject:object forKey:va_arg(more, id)];
    }
    va_end(more);
    return [[self alloc] initWithDictionary:result];
}
+ (instancetype)dictionaryWithContentsOfURL:(NSURL *)url {
    return [[self alloc] initWithContentsOfURL:url];
}
+ (instancetype)dictionaryWithContentsOfFile:(NSString *)path {
    return [[self alloc] initWithContentsOfFile:path];
}
- (instancetype)initWithContentsOfFile:(NSString *)path {
    return [self initWithContentsOfURL:[NSURL fileURLWithPath:path]];
}
- (instancetype)initWithContentsOfURL:(NSURL *)url {
    NSData *data = [NSData dataWithContentsOfURL:url];
    if (!data) return nil;
    id list = [NSPropertyListSerialization propertyListWithData:data options:0 format:NULL error:NULL];
    return [list isKindOfClass:[NSDictionary class]] ? [self initWithDictionary:list] : nil;
}
+ (instancetype)dictionaryWithDictionary:(NSDictionary *)other {
    return [[self alloc] initWithDictionary:other];
}
- (instancetype)initWithDictionary:(NSDictionary *)other {
    NSArray *keys = other.allKeys;
    NSUInteger count = keys.count;
    __strong id *lists = (__strong id *)idunn_allocate(2 * count * sizeof(id));
    for (NSUInteger i = 0; i < count; i++) {
        lists[i] = keys[i];
        lists[count + i] = other[keys[i]];
    }
    self = [self initWithObjects:lists + count forKeys:lists count:count];
    for (NSUInteger i = 0; i < 2 * count; i++) lists[i] = nil;
    free((void *)lists);
    return self;
}
- (id)objectForKeyedSubscript:(id)key {
    return [self objectForKey:key];
}
- (NSArray *)allKeys {
    NSMutableArray *keys = [NSMutableArray array];
    for (id key in self) [keys addObject:key];
    return keys;
}
- (NSArray *)allValues {
    NSMutableArray *values = [NSMutableArray array];
    for (id key in self) [values addObject:self[key]];
    return values;
}
- (BOOL)isEqualToDictionary:(NSDictionary *)other {
    if (!other || self.count != other.count) return NO;
    for (id key in self) {
        if (![self[key] isEqual:other[key]]) return NO;
    }
    return YES;
}
- (void)enumerateKeysAndObjectsUsingBlock:(void (^)(id, id, BOOL *))block {
    BOOL stop = NO;
    for (id key in self) {
        block(key, self[key], &stop);
        if (stop) break;
    }
}
@end

static void fill(struct table *table, const id *objects, const id<NSCopying> *keys, NSUInteger count) {
    for (NSUInteger i = 0; i < count; i++) {
        if (!objects[i] || !keys[i]) {
            [NSException raise:NSInvalidArgumentException format:@"entry %lu for a dictionary is nil", i];
        }
        idunn_table_set(table, [keys[i] copyWithZone:NULL], objects[i], YES);
    }
}
// What both classes with a table have.
#define TABLE_METHODS                                                                              \
    -(instancetype)initWithObjects : (const id[])objects forKeys                                   \
        : (const id<NSCopying>[])keys count : (NSUInteger)count {                                  \
        if ((self = [super init])) fill(&table, objects, keys, count);                             \
        return self;                                                                               \
    }                                                                                              \
    -(void)dealloc { idunn_table_clear(&table); }                                                  \
    -(NSUInteger)count { return table.count; }                                                     \
    -(id)objectForKey : (id)key { return idunn_table_value(&table, key); }                         \
    -(NSEnumerator *)keyEnumerator { return [self.allKeys objectEnumerator]; }                     \
    -(NSUInteger)countByEnumeratingWithState : (NSFastEnumerationState *)state objects             \
        : (__unsafe_unretained id *)buffer count : (NSUInteger)size {                              \
        return idunn_table_enumerate(&table, state, buffer, size);                                 \
    }

@implementation IdunnDictionary
TABLE_METHODS
- (id)copyWithZone:(void *)zone {
    return self;
}
@end

// `@{}` is this one object.
@interface IdunnEmptyDictionary : IdunnDictionary
@end
@implementation IdunnEmptyDictionary
+ (void)load {
    idunn_never_free(self);
}
@end
CONSTANT_OBJECT(__NSDictionary0__struct, IdunnEmptyDictionary, struct table, {0});
// Older compilers load it from here (clang CGObjC.cpp).
EXPORT const void *const __NSDictionary0__ = &__NSDictionary0__struct;

// Newer compilers write a dictionary of constants as an object with this
// layout. Its keys are strings.
EXPORT @interface NSConstantDictionary : NSDictionary {
    NSUInteger options, count;
    const void *const *keys, *const *objects;
}
@end
@implementation NSConstantDictionary
+ (void)load {
    idunn_never_free(self);
}
- (NSUInteger)count {
    return count;
}
- (id)objectForKey:(id)key {
    for (NSUInteger i = 0; i < count; i++) {
        if ([(__bridge id)keys[i] isEqual:key]) return (__bridge id)objects[i];
    }
    return nil;
}
- (NSEnumerator *)keyEnumerator {
    return [self.allKeys objectEnumerator];
}
- (NSUInteger)countByEnumeratingWithState:(NSFastEnumerationState *)state
                                  objects:(__unsafe_unretained id *)buffer
                                    count:(NSUInteger)size {
    if (state->state) return 0;
    state->state = 1;
    state->itemsPtr = (__unsafe_unretained id *)(void *)keys;
    state->mutationsPtr = &state->state;
    return count;
}
- (id)copyWithZone:(void *)zone {
    return self;
}
@end

@implementation NSMutableDictionary
+ (instancetype)allocWithZone:(void *)zone {
    if (self == [NSMutableDictionary class]) return (id)[IdunnMutableDictionary allocWithZone:zone];
    return [super allocWithZone:zone];
}
- (void)setObject:(id)object forKey:(id<NSCopying>)key {
    [self doesNotRecognizeSelector:_cmd];
}
- (void)removeObjectForKey:(id)key {
    [self doesNotRecognizeSelector:_cmd];
}
@end

@implementation NSMutableDictionary (Changing)
+ (instancetype)dictionaryWithCapacity:(NSUInteger)capacity {
    return [[self alloc] init];
}
- (instancetype)initWithCapacity:(NSUInteger)capacity {
    return [self init];
}
- (void)setObject:(id)object forKeyedSubscript:(id<NSCopying>)key {
    if (object) {
        [self setObject:object forKey:key];
    } else {
        [self removeObjectForKey:key];
    }
}
- (void)setValue:(id)value forKey:(NSString *)key {
    self[key] = value;
}
- (void)addEntriesFromDictionary:(NSDictionary *)other {
    for (id key in other) [self setObject:other[key] forKey:key];
}
- (void)removeAllObjects {
    for (id key in self.allKeys) [self removeObjectForKey:key];
}
@end

@implementation IdunnMutableDictionary
TABLE_METHODS
- (void)setObject:(id)object forKey:(id<NSCopying>)key {
    if (!object || !key) {
        [NSException raise:NSInvalidArgumentException
                    format:@"%@ for a dictionary is nil", object ? @"the key" : @"the object"];
    }
    idunn_table_set(&table, [key copyWithZone:NULL], object, YES);
}
- (void)removeObjectForKey:(id)key {
    idunn_table_remove(&table, key);
}
- (void)removeAllObjects {
    idunn_table_clear(&table);
}
@end
