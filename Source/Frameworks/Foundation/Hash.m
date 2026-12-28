// The hash table behind NSDictionary and NSSet, with linear probing. At most
// three quarters of it are in use, so a search always ends.
#include "Foundation.h"

static NSUInteger hash_of(id key) {
    NSUInteger hash = [key hash] * 0x9e3779b97f4a7c15ul;
    return hash ^ hash >> 32;
}

// The place of the key, or the free one where it would go.
static NSUInteger probe(const struct table *table, id key, NSUInteger hash) {
    NSUInteger at = hash & (table->capacity - 1);
    while (table->keys[at]) {
        if (table->hashes[at] == hash && (table->keys[at] == key || [table->keys[at] isEqual:key])) break;
        at = (at + 1) & (table->capacity - 1);
    }
    return at;
}

id idunn_table_key(const struct table *table, id key) {
    return table->count && key ? table->keys[probe(table, key, hash_of(key))] : nil;
}
id idunn_table_value(const struct table *table, id key) {
    return table->count && key ? table->values[probe(table, key, hash_of(key))] : nil;
}

// Move a reference to a free place without counting.
static void move(__strong id *to, __strong id *from) { memcpy((void *)to, (void *)from, sizeof *to); }

static void grow(struct table *table, BOOL has_values) {
    struct table old = *table;
    table->capacity = old.capacity ? 2 * old.capacity : 4;
    table->keys = (__strong id *)idunn_allocate(table->capacity * sizeof(id));
    table->hashes = idunn_allocate(table->capacity * sizeof(NSUInteger));
    if (has_values) table->values = (__strong id *)idunn_allocate(table->capacity * sizeof(id));
    for (NSUInteger i = 0; i < old.capacity; i++) {
        if (!old.keys[i]) continue;
        NSUInteger at = old.hashes[i] & (table->capacity - 1);
        while (table->keys[at]) at = (at + 1) & (table->capacity - 1);
        move(&table->keys[at], &old.keys[i]);
        if (has_values) move(&table->values[at], &old.values[i]);
        table->hashes[at] = old.hashes[i];
    }
    free((void *)old.keys);
    free((void *)old.values);
    free(old.hashes);
}

void idunn_table_set(struct table *table, id key, id value, BOOL has_values) {
    if (4 * (table->count + 1) > 3 * table->capacity) grow(table, has_values);
    NSUInteger hash = hash_of(key), at = probe(table, key, hash);
    if (!table->keys[at]) {
        table->keys[at] = key;
        table->hashes[at] = hash;
        table->count++;
        table->changes++;
    }
    if (has_values) table->values[at] = value;
}

void idunn_table_remove(struct table *table, id key) {
    if (!table->count || !key) return;
    NSUInteger mask = table->capacity - 1, gap = probe(table, key, hash_of(key));
    if (!table->keys[gap]) return;
    // They are released last, when the table is in order again.
    id old_key = table->keys[gap], old_value = table->values ? table->values[gap] : nil;
    table->count--;
    table->changes++;
    for (NSUInteger at = (gap + 1) & mask; table->keys[at]; at = (at + 1) & mask) {
        if (((at - table->hashes[at]) & mask) < ((at - gap) & mask)) continue;
        table->keys[gap] = table->keys[at];
        table->hashes[gap] = table->hashes[at];
        if (table->values) table->values[gap] = table->values[at];
        gap = at;
    }
    table->keys[gap] = nil;
    if (table->values) table->values[gap] = nil;
    (void)old_key;
    (void)old_value;
}

void idunn_table_clear(struct table *table) {
    struct table old = *table;
    *table = (struct table){.changes = old.changes + 1};
    for (NSUInteger i = 0; i < old.capacity; i++) {
        old.keys[i] = nil;
        if (old.values) old.values[i] = nil;
    }
    free((void *)old.keys);
    free((void *)old.values);
    free(old.hashes);
}

id idunn_table_next(const struct table *table, NSUInteger *position, id *value) {
    while (*position < table->capacity) {
        NSUInteger at = (*position)++;
        if (!table->keys[at]) continue;
        if (value) *value = table->values[at];
        return table->keys[at];
    }
    return nil;
}

NSUInteger idunn_table_enumerate(struct table *table, NSFastEnumerationState *state,
                                 __unsafe_unretained id *buffer, NSUInteger size) {
    NSUInteger count = 0;
    state->itemsPtr = buffer;
    state->mutationsPtr = &table->changes;
    for (; count < size && state->state < table->capacity; state->state++) {
        if (table->keys[state->state]) buffer[count++] = table->keys[state->state];
    }
    return count;
}

// NSMapTable accepts keys that do not implement NSCopying. A weak key
// must keep its hash after the object disappears so it can be removed.
// Keys can also be any pointers, such as a Method, which no code here may retain
// or send a message to.
static BOOL are_objects(NSUInteger options) {
    NSUInteger personality = options & 0xff00;
    return personality == NSPointerFunctionsObjectPersonality || personality == NSPointerFunctionsObjectPointerPersonality;
}
@interface IdunnMapKey : NSObject {
    @public
    __weak id weak;
    id strong;
    const void *raw; // not held at all
    BOOL identity;
    NSUInteger saved_hash;
}
- (instancetype)initWithKey:(const void *)key options:(NSUInteger)options;
- (id)object;
@end
@implementation IdunnMapKey
- (instancetype)initWithKey:(const void *)key options:(NSUInteger)options {
    if (!(self = [super init])) return nil;
    NSUInteger memory = options & 255;
    identity = (options & 0xff00) != NSPointerFunctionsObjectPersonality;
    if (memory == NSPointerFunctionsWeakMemory) weak = (__bridge id)key;
    else if (memory == NSPointerFunctionsStrongMemory && are_objects(options)) strong = (__bridge id)key;
    else raw = key;
    saved_hash = identity ? (NSUInteger)key : [(__bridge id)key hash];
    return self;
}
// Not for keys that are no objects.
- (id)object { return strong ?: raw ? (__bridge id)raw : weak; }
- (NSUInteger)hash { return saved_hash; }
- (BOOL)isEqual:(id)other {
    if (self == other) return YES;
    if (![other isKindOfClass:[IdunnMapKey class]]) return NO;
    IdunnMapKey *key = other;
    // The key to look for can be held where the one in the table is not.
    if (identity && (raw || key->raw)) {
        const void *own = raw ? raw : (__bridge const void *)strong;
        return own == (key->raw ? key->raw : (__bridge const void *)key->strong);
    }
    id a = self.object, b = key.object;
    return a && (a == b || (!identity && [a isEqual:b]));
}
@end

@interface IdunnWeakValue : NSObject
@property(weak) id object;
@end
@implementation IdunnWeakValue
@end

@implementation NSMapTable {
    struct table table;
    NSUInteger key_options, value_options;
    BOOL weak_values;
}
+ (instancetype)mapTableWithKeyOptions:(NSUInteger)keys valueOptions:(NSUInteger)values {
    return [[self alloc] initWithKeyOptions:keys valueOptions:values capacity:0];
}
+ (instancetype)strongToStrongObjectsMapTable { return [self mapTableWithKeyOptions:0 valueOptions:0]; }
+ (instancetype)strongToWeakObjectsMapTable {
    return [self mapTableWithKeyOptions:0 valueOptions:NSPointerFunctionsWeakMemory];
}
+ (instancetype)weakToStrongObjectsMapTable {
    return [self mapTableWithKeyOptions:NSPointerFunctionsWeakMemory valueOptions:0];
}
+ (instancetype)weakToWeakObjectsMapTable {
    return [self mapTableWithKeyOptions:NSPointerFunctionsWeakMemory valueOptions:NSPointerFunctionsWeakMemory];
}
- (instancetype)initWithKeyOptions:(NSUInteger)keys valueOptions:(NSUInteger)values capacity:(NSUInteger)capacity {
    if (!(self = [super init])) return nil;
    key_options = keys;
    value_options = values;
    weak_values = (values & 255) == NSPointerFunctionsWeakMemory;
    return self;
}
- (void)dealloc { idunn_table_clear(&table); }
// The holders of keys and values never change, so both tables can share them.
- (id)copyWithZone:(void *)zone {
    NSMapTable *copy = [[[self class] alloc] initWithKeyOptions:key_options valueOptions:value_options capacity:0];
    [self discardExpired];
    NSUInteger position = 0;
    id key, value;
    while ((key = idunn_table_next(&table, &position, &value))) idunn_table_set(&copy->table, key, value, YES);
    return copy;
}
- (void)removeAllObjects { idunn_table_clear(&table); }
// The key to look for. Only one that is no object has the same options as in the table.
- (IdunnMapKey *)idunnLookup:(const void *)key {
    return [[IdunnMapKey alloc] initWithKey:key options:are_objects(key_options) ? key_options & ~255ul : key_options];
}
- (id)objectForKey:(__unsafe_unretained id)key {
    if (!key) return nil;
    IdunnMapKey *lookup = [self idunnLookup:(__bridge const void *)key];
    id found = idunn_table_value(&table, lookup);
    return weak_values ? [(IdunnWeakValue *)found object] : found;
}
- (void)removeObjectForKey:(__unsafe_unretained id)key {
    if (key) idunn_table_remove(&table, [self idunnLookup:(__bridge const void *)key]);
}
- (void)discardExpired {
    if (!weak_values && (key_options & 255) != NSPointerFunctionsWeakMemory) return;
    NSUInteger position = 0;
    IdunnMapKey *key;
    id value;
    NSMutableArray *expired = nil;
    while ((key = idunn_table_next(&table, &position, &value))) {
        if ((key->raw || key.object) && (!weak_values || [(IdunnWeakValue *)value object])) continue;
        if (!expired) expired = [NSMutableArray array];
        [expired addObject:key];
    }
    for (IdunnMapKey *old in expired) idunn_table_remove(&table, old);
}
- (void)setObject:(id)object forKey:(__unsafe_unretained id)key {
    if (!key || !object) {
        [self removeObjectForKey:key];
        return;
    }
    const void *pointer = (__bridge const void *)key;
    if (4 * (table.count + 1) > 3 * table.capacity) [self discardExpired];
    id copy;
    if ((key_options & NSPointerFunctionsCopyIn) && are_objects(key_options)) {
        copy = [(__bridge id)pointer copy];
        pointer = (__bridge const void *)copy;
    }
    if (value_options & NSPointerFunctionsCopyIn) object = [object copy];
    if (weak_values) {
        IdunnWeakValue *box = [IdunnWeakValue new];
        box.object = object;
        object = box;
    }
    idunn_table_set(&table, [[IdunnMapKey alloc] initWithKey:pointer options:key_options], object, YES);
}
- (NSUInteger)count {
    [self discardExpired];
    return table.count;
}
- (NSArray *)idunnObjects:(BOOL)keys {
    [self discardExpired];
    NSMutableArray *objects = [NSMutableArray array];
    NSUInteger position = 0;
    IdunnMapKey *key;
    id value;
    while ((key = idunn_table_next(&table, &position, &value))) {
        id item = keys ? key.object : weak_values ? [(IdunnWeakValue *)value object] : value;
        if (item) [objects addObject:item];
    }
    return objects;
}
// The enumerator holds the keys, which only objects allow.
- (NSEnumerator *)keyEnumerator {
    if (!are_objects(key_options)) [self doesNotRecognizeSelector:_cmd];
    return [[self idunnObjects:YES] objectEnumerator];
}
- (NSEnumerator *)objectEnumerator { return [[self idunnObjects:NO] objectEnumerator]; }
- (NSUInteger)countByEnumeratingWithState:(NSFastEnumerationState *)state
                                  objects:(__unsafe_unretained id *)buffer count:(NSUInteger)size {
    state->itemsPtr = buffer;
    state->mutationsPtr = &table.changes;
    NSUInteger count = 0;
    while (count < size) {
        id value;
        IdunnMapKey *key = idunn_table_next(&table, &state->state, &value);
        if (!key) break;
        if (key->raw) {
            if (!weak_values || [(IdunnWeakValue *)value object]) buffer[count++] = (__bridge __unsafe_unretained id)key->raw;
            continue;
        }
        __autoreleasing id object = key.object;
        if (object && (!weak_values || [(IdunnWeakValue *)value object])) buffer[count++] = object;
    }
    return count;
}
@end
